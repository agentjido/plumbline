defmodule Plumbline.Contracts.Climb.ScenarioInvestigateMissingEvidenceTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Next action", "Investigate missing evidence" do
    standard = Standard.new!("package", [Check.new!(:required, "coverage", min: 90)])
    result = Plumbline.assess(standard, %{})

    assert [%{fact: "coverage", status: :unknown, actual: nil, action: :investigate}] =
             Plumbline.climb(result)

    refute Plumbline.passed?(result)
  end
end
