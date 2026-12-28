defmodule Plumbline.Contracts.Ratchet.ScenarioRemoveARequiredBehaviorTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Config, Ratchet}

  scenario "Standard ratchet", "Remove a required behavior" do
    snapshot = fn names ->
      Config.standard!("package", [:test, behavior: [requirements: names, features: []]])
      |> Ratchet.snapshot([])
    end

    base = snapshot.(["read report", "write report"])
    head = snapshot.(["read report"])
    findings = Ratchet.compare(base, head)

    assert [{:loosened, "check package.behavior.requirement_write_report removed"}] = findings
    refute Ratchet.verdict(findings, nil, []).passed
  end
end
