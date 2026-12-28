defmodule Plumbline.Contracts.Assessment.ScenarioApplyTheConfiguredMinimumTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Package assessment", "Apply the configured minimum" do
    assess = fn minimum ->
      standard = Standard.new!("package", [Check.new!(:required, "coverage", min: minimum)])
      Plumbline.assess(standard, %{"coverage" => 90})
    end

    current = assess.(90)
    assert Plumbline.passed?(current)
    assert Plumbline.met?(current)
    assert [%{status: :met, actual: 90, rule: %{min: 90}}] = current.results
    assert Plumbline.climb(current) == []

    stricter = assess.(95)
    refute Plumbline.passed?(stricter)
    refute Plumbline.met?(stricter)
    assert [%{status: :drift, actual: 90, rule: %{min: 95}, gap: 5}] = Plumbline.climb(stricter)
  end
end
