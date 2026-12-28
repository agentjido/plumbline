defmodule Plumbline.Contracts.Climb.ScenarioSelectRequirementsBeforeGoalsTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Next action", "Select requirements before goals" do
    standard =
      Standard.new!("package", [
        Check.new!(:goal, "coverage", min: 95),
        Check.new!(:required, "format", equals: 0),
        Check.new!(:required, "compile", equals: 0)
      ])

    result = Plumbline.assess(standard, %{"coverage" => 92, "format" => 1, "compile" => 1})

    assert [%{fact: "format"} = first] = Plumbline.climb(result, limit: 1)
    assert [^first, %{fact: "compile"}, %{fact: "coverage"}] = Plumbline.climb(result)
  end
end
