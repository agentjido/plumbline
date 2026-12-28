defmodule PlumblineTest do
  use ExUnit.Case, async: true

  alias Plumbline.{Assessment, Check, Standard}

  test "all unmet checks count even when the first check passes" do
    standard =
      Standard.new!("service", [
        Check.new!(:required, "ready", equals: true),
        Check.new!(:required, "latency", max: 250),
        Check.new!(:required, "errors", max: 0)
      ])

    result = Plumbline.assess(standard, %{"ready" => true, "latency" => 320, "errors" => 1})
    refute Plumbline.passed?(result)
    refute Plumbline.met?(result)
    assert [first, second] = Plumbline.climb(result)
    assert [first.fact, second.fact] == ["latency", "errors"]
    assert Plumbline.climb(result, limit: 1) == [first]
  end

  test "a standard can be reassessed with new facts" do
    standard =
      Standard.new!("service", [
        Check.new!("ready", "up", equals: true),
        Check.new!("latency", "ms", max: 100, unit: "ms")
      ])

    first = Plumbline.assess(standard, %{"up" => true, "ms" => 125})
    refute Assessment.passed?(first)
    assert [%{id: "service.latency", gap: 25, unit: "ms"}] = Assessment.climb(first)

    next = Plumbline.assess(standard, %{"up" => true, "ms" => 100})
    assert Assessment.passed?(next)
    assert Assessment.met?(next)
    assert Assessment.climb(next) == []
  end

  test "a skipped requirement passes with its reason but is never met or a prerequisite" do
    ready = Check.new!("ready", "up", equals: true)
    device = Check.new!("device", "device", equals: true)
    smoke = Check.new!("smoke", "smoke", equals: true, requires: ["device"])
    skip = %{reason: "Needs a device"}
    skips = %{"service.device" => skip}
    # The device fact would meet its check, so only the skip explains each row.
    facts = %{"up" => true, "device" => true, "smoke" => true}

    result = Plumbline.assess(Standard.new!("service", [ready, device]), facts, skips: skips)
    assert [%{status: :met}, %{status: :skipped, skip: ^skip, action: :none}] = result.results
    assert Assessment.passed?(result)
    refute Assessment.met?(result)
    assert Assessment.climb(result) == []

    failing = Plumbline.assess(Standard.new!("service", [ready, device]), %{}, skips: skips)
    refute Assessment.passed?(failing)
    assert [%{id: "service.ready"}] = Assessment.climb(failing)

    dependent = Plumbline.assess(Standard.new!("service", [device, smoke]), facts, skips: skips)
    assert [_, %{status: :unknown, blocked_by: ["service.device"]}] = dependent.results
    refute Assessment.passed?(dependent)

    for bad <- [%{"service.other" => skip}, %{"service.device" => %{reason: " "}}, [skip]] do
      assert_raise ArgumentError, ~r/expected skips/, fn ->
        Plumbline.assess(Standard.new!("service", [device]), facts, skips: bad)
      end
    end
  end
end
