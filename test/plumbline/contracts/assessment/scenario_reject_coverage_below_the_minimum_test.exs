defmodule Plumbline.Contracts.Assessment.ScenarioRejectCoverageBelowTheMinimumTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Package assessment", "Reject coverage below the minimum" do
    standard =
      Standard.new!("package", [
        Check.new!(:required, "test", equals: 0),
        Check.new!(:required, "coverage", min: 90, requires: ["test"])
      ])

    result = Plumbline.assess(standard, %{"test" => 0, "coverage" => 89})
    refute Plumbline.passed?(result)
    assert [%{status: :met}, %{status: :drift, fact: "coverage", gap: 1}] = result.results
  end
end
