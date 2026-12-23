defmodule Perf.AssessmentTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Assessment, Check, Standard}

  setup do
    checks = for n <- 1..1000, do: Check.new!("check_#{n}", "count", min: n)
    %{standard: Standard.new!("load", checks)}
  end

  @tag :load
  test "a shared fact satisfies each threshold up to its value", %{standard: standard} do
    result = Plumbline.assess(standard, %{"count" => 500})
    assert Enum.frequencies_by(result.results, & &1.status) == %{met: 500, drift: 500}
    assert [%{id: "load.check_501"}] = Assessment.climb(result, limit: 1)
  end

  @tag :bench
  test "assess 1000 checks against one measurement", %{standard: standard} do
    result = Plumbline.assess(standard, %{"count" => 1000})
    assert Assessment.met?(result)
    assert length(result.results) == 1000
  end
end
