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

  test "obsolete advisory declarations cannot silently change a CI verdict" do
    assert_raise ArgumentError, ~r/remove :goal/, fn -> Check.new!(:goal, "coverage", min: 95) end

    for value <- [false, true] do
      assert_raise ArgumentError, ~r/remove the :required option/, fn ->
        Check.new!("coverage", "coverage", min: 95, required: value)
      end
    end
  end

  test "a fact name cannot make a failing check informational" do
    check = Check.new!(:required, "llm.example.findings", max: 0)
    result = Plumbline.assess(Standard.new!("project", [check]), %{check.fact => 1})
    refute Plumbline.passed?(result)
    assert [row] = result.results
    refute row[:review]
    assert row.rule == %{max: 0}
    refute Map.has_key?(row, :target)
  end

  test "a label is a single line of text and does not change the rule" do
    check = Check.new!(:required, "export", equals: 0, label: "Vérifier l’export")
    assert check.rule == %{equals: 0}
    assert check.id == "export"

    for label <- [nil, 42, "", "   ", "one\ntwo", "one\rtwo", <<255>>] do
      assert_raise ArgumentError, ~r/label/, fn ->
        Check.new!("smoke", "export", equals: 0, label: label)
      end
    end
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
        Check.new!("nonnegative", "ms", min: 0),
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
        Check.new!("minimum", "ms", min: 390)
      ])

    evidence = %{
      "ms" => %{source: "service", expires_at: DateTime.add(@at, 1), cases: [%{id: "query"}]}
    }

    a = Plumbline.assess(standard, %{"ms" => 320}, evidence: evidence, at: @at)
    refute Assessment.passed?(a)
    refute Assessment.met?(a)
    assert [%{gap: 70, evidence: %{cases: [%{id: "query"}]}}] = Assessment.climb(a)
    b = Plumbline.assess(standard, %{"ms" => 400})
    assert Assessment.met?(b)
    assert Assessment.climb(b) == []

    exception = %{reason: "accepted", expires: ~D[2026-12-22]}

    for entries <- [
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
        Check.new!(:required, "coverage", min: 95),
        Check.new!(:required, "setup", equals: 0),
        Check.new!(:required, "compile", equals: 0, requires: ["setup"])
      ])

    standard =
      Standard.new!("project", [
        build,
        Check.new!("audit", "audit", equals: 0, severity: :critical),
        Check.new!(:required, "accuracy", min: 95)
      ])

    result = Plumbline.assess(standard, %{"compile" => 1, "setup" => 1, "audit" => 1})

    assert Enum.at(result.results, 2).blocked_by == ["project.build.setup"]
    assert [%{id: "project.build.coverage"}] = Assessment.climb(result, limit: 1)

    assert Enum.map(Assessment.climb(result), & &1.fact) == [
             "coverage",
             "setup",
             "audit",
             "accuracy"
           ]

    assert [%{action: :investigate}, _, _, %{action: :investigate}] = Assessment.climb(result)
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
