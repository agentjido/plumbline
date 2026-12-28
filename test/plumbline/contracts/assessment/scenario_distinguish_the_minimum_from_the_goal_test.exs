defmodule Plumbline.Contracts.Assessment.ScenarioDistinguishTheMinimumFromTheGoalTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Package assessment", "Distinguish the minimum from the goal" do
    standard =
      Standard.new!("package", [
        Check.new!("minimum", "coverage", min: 90),
        Check.new!("goal", "coverage", min: 95, required: false)
      ])

    minimum = Plumbline.assess(standard, %{"coverage" => 90})
    assert Plumbline.passed?(minimum)
    refute Plumbline.met?(minimum)
    assert [%{id: "package.goal", gap: 5}] = Plumbline.climb(minimum)

    goal = Plumbline.assess(standard, %{"coverage" => 95})
    assert Plumbline.passed?(goal)
    assert Plumbline.met?(goal)
    assert Plumbline.climb(goal) == []
  end
end
