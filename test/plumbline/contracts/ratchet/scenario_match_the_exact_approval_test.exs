defmodule Plumbline.Contracts.Ratchet.ScenarioMatchTheExactApprovalTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Ratchet, Standard}

  scenario "Standard ratchet", "Match the exact approval" do
    snapshot = fn min ->
      Standard.new!("package", [Check.new!(:required, "coverage", min: min)])
      |> Ratchet.snapshot([])
    end

    findings = Ratchet.compare(snapshot.(90), snapshot.(85))

    approve = fn min ->
      approval =
        Ratchet.parse_approval("""
        reason: Restore the coverage minimum after the parser migration.
        change: check package.coverage: min 90 -> min #{min}
        """)

      Ratchet.verdict(findings, approval, approval_path: Ratchet.approval_path(42))
    end

    refute approve.(80).passed
    assert approve.(85).passed
  end
end
