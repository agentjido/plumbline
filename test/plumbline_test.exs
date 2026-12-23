defmodule PlumblineTest do
  use ExUnit.Case, async: true

  alias Plumbline.{Assessment, Check, Standard}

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
end
