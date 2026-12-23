defmodule Plumbline.AssessmentTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Assessment, Check, Standard}

  @at ~U[2026-12-22 12:00:00Z]

  test "a declaration tree flattens once and prerequisites use the complete local path" do
    checks = [
      Check.new!("enabled", "running", equals: true),
      Check.new!("ready", "ready", equals: true, requires: ["enabled"], repairable: true)
    ]

    standard = Standard.new!("web", [Standard.new!("api", checks)])
    assessment = Plumbline.assess(standard, %{"ready" => false})

    assert [
             %{id: "web.api.enabled", status: :unknown},
             %{id: "web.api.ready", action: :blocked, blocked_by: ["web.api.enabled"]}
           ] = assessment.results

    refute Assessment.passed?(assessment)
    assert [%{id: "web.api.enabled"}] = Assessment.climb(assessment, limit: 1)
    assert_raise ArgumentError, fn -> Assessment.climb(assessment, limit: 0) end
  end

  test "reject malformed or ambiguous declarations before reading any facts" do
    for opts <- [
          [min: 1, min: 2],
          [min: 0, foo: true],
          [equals: true, required: 1],
          [max: 2, severity: :error],
          [max: 1, unit: 2],
          [min: 0, requires: ["a", "a"]],
          nil
        ] do
      assert_raise ArgumentError, fn -> Check.new!("x", "a", opts) end
    end

    for {id, fact} <- [{"x..y", "a"}, {:x, "a"}, {"x", " "}] do
      assert_raise ArgumentError, fn -> Check.new!(id, fact, equals: false) end
    end

    a = Check.new!("a", "x", min: 0, requires: ["b"])
    b = Check.new!("b", "x", max: 5, requires: ["a"])

    for members <- [[], [a], [a, b], [a, a], [:bad]] do
      assert_raise ArgumentError, fn -> Standard.new!("group", members) end
    end

    assert_raise ArgumentError, fn -> Standard.new!("x.y", [a]) end
  end

  test "collection errors and stale observations never reuse a passing reading" do
    standard =
      Standard.new!("prod", [
        Check.new!("slow", "ms", max: 100),
        Check.new!("goal", "ms", max: 50, required: false),
        Check.new!("alive", "up", equals: true)
      ])

    facts = %{"ms" => 0, "up" => true}

    for {metadata, reason} <- [
          {%{expires_at: @at}, :stale_evidence},
          {%{status: :partial}, :incomplete_evidence}
        ] do
      a = Plumbline.assess(standard, facts, at: @at, evidence: %{"ms" => metadata})

      assert [
               %{status: :unknown, actual: nil, reason: ^reason, evidence: ^metadata},
               %{reason: ^reason},
               %{status: :met}
             ] = a.results

      refute Assessment.passed?(a)
    end

    a = Plumbline.assess(standard, facts, errors: %{"ms" => :timeout})
    assert a.errors == %{"ms" => :timeout}
    assert Enum.map(a.results, & &1.reason) == [:collection_error, :collection_error, nil]

    assert_raise ArgumentError, fn ->
      Plumbline.assess(standard, facts, evidence: %{"ms" => %{expires_at: @at}})
    end

    assert_raise ArgumentError, fn ->
      Plumbline.assess(standard, facts, errors: %{"bad" => :timeout})
    end

    assert_raise ArgumentError, fn -> Plumbline.assess(standard, facts, errors: :timeout) end

    assert_raise ArgumentError, fn ->
      Plumbline.assess(standard, facts, evidence: %{"ms" => nil})
    end

    assert_raise ArgumentError, fn -> Plumbline.assess(standard, []) end
  end

  test "one explicit timestamp and one reading suffice for both latency checks" do
    standard =
      Standard.new!("production", [
        Check.new!("limit", "ms", max: 500),
        Check.new!("goal", "ms", max: 250, required: false)
      ])

    evidence = %{
      "ms" => %{source: "service", expires_at: DateTime.add(@at, 1), cases: [%{id: "query"}]}
    }

    a = Plumbline.assess(standard, %{"ms" => 320}, evidence: evidence, at: @at)
    assert Assessment.passed?(a)
    refute Assessment.met?(a)
    assert [%{gap: 70, evidence: %{cases: [%{id: "query"}]}}] = Assessment.climb(a)
    b = Plumbline.assess(standard, %{"ms" => 0})
    assert Assessment.met?(b)
    assert Assessment.climb(b) == []

    exception = %{reason: "accepted", expires: ~D[2026-12-22]}

    for entries <- [
          %{"production.goal" => exception},
          %{"other" => exception},
          %{"production.limit" => %{}},
          %{"production.limit" => %{exception | reason: " "}}
        ] do
      assert_raise ArgumentError, fn ->
        Plumbline.assess(standard, %{}, at: @at, exceptions: entries)
      end
    end

    assert_raise ArgumentError, fn ->
      Plumbline.assess(standard, %{}, exceptions: %{"production.limit" => exception})
    end
  end

  test "climb keeps nested declaration order and selects prerequisites before applying the limit" do
    build =
      Standard.new!("build", [
        Check.new!(:goal, "coverage", min: 95),
        Check.new!(:required, "setup", equals: 0),
        Check.new!(:required, "compile", equals: 0, requires: ["setup"])
      ])

    standard =
      Standard.new!("project", [
        build,
        Check.new!("audit", "audit", equals: 0, severity: :critical),
        Check.new!(:goal, "accuracy", min: 95)
      ])

    result = Plumbline.assess(standard, %{"compile" => 1, "setup" => 1, "audit" => 1})

    assert Enum.at(result.results, 2).blocked_by == ["project.build.setup"]
    assert [%{id: "project.build.setup"}] = Assessment.climb(result, limit: 1)

    assert Enum.map(Assessment.climb(result), & &1.fact) == [
             "setup",
             "audit",
             "coverage",
             "accuracy"
           ]

    assert [_, _, %{action: :investigate}, _] = Assessment.climb(result)
  end

  test "a shared fact cannot bypass an unmet prerequisite or unblock later checks" do
    standard =
      Standard.new!("p", [
        Check.new!(:required, "setup", equals: 0),
        Check.new!("free", "shared", equals: 0),
        Check.new!("guarded", "shared", equals: 0, requires: ["setup"]),
        Check.new!(:required, "last", equals: 0, requires: ["guarded"])
      ])

    result = Plumbline.assess(standard, %{"setup" => 1, "shared" => 0, "last" => 0})

    assert [
             %{status: :drift},
             %{status: :met},
             %{status: :unknown, actual: nil, action: :blocked, blocked_by: ["p.setup"]},
             %{status: :unknown, blocked_by: ["p.guarded"]}
           ] = result.results

    assert [%{id: "p.setup"}] = Assessment.climb(result)
  end
end
