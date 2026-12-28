defmodule Plumbline.Contracts.Climb.ScenarioResolveAPrerequisiteFirstTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Next action", "Resolve a prerequisite first" do
    standard =
      Standard.new!("package", [
        Check.new!(:required, "compile", equals: 0),
        Check.new!(:required, "test", equals: 0, requires: ["compile"])
      ])

    blocked = Plumbline.assess(standard, %{"compile" => 1, "test" => 2})
    assert [_, %{blocked_by: ["package.compile"]}] = blocked.results
    assert [%{fact: "compile"}] = Plumbline.climb(blocked)

    ready = Plumbline.assess(standard, %{"compile" => 0, "test" => 2})
    assert [%{fact: "test", status: :drift}] = Plumbline.climb(ready)
  end
end
