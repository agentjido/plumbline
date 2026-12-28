defmodule Plumbline.Contracts.Ratchet.ScenarioRaiseTheCoverageMinimumTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Ratchet, Standard}

  scenario "Standard ratchet", "Raise the coverage minimum" do
    snapshot = fn min ->
      Standard.new!("package", [Check.new!(:required, "coverage", min: min)])
      |> Ratchet.snapshot([])
    end

    findings = Ratchet.compare(snapshot.(90), snapshot.(92))
    assert [{:tightened, "check package.coverage: min 90 -> min 92"}] = findings
    assert Ratchet.verdict(findings, nil, []).passed
  end
end
