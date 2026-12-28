defmodule Plumbline.Contracts.Climb.ScenarioSelectChecksInDeclarationOrderTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Next action", "Select checks in declaration order" do
    standard =
      Standard.new!("package", [
        Check.new!(:required, "coverage", min: 95),
        Check.new!(:required, "format", equals: 0),
        Check.new!(:required, "compile", equals: 0)
      ])

    result = Plumbline.assess(standard, %{"coverage" => 92, "format" => 1, "compile" => 1})

    assert [%{fact: "coverage"} = first] = Plumbline.climb(result, limit: 1)
    assert [^first, %{fact: "format"}, %{fact: "compile"}] = Plumbline.climb(result)
  end
end
