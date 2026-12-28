defmodule Plumbline.Contracts.Prompts.ScenarioProtectTheSpecDuringARetryTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.Config
  alias Plumbline.Plugins.LLM.{Codex, Specs}

  scenario "Prompt behavior", "Protect the spec during a retry" do
    spec = Specs.load!("assessment", Config.load!())

    [{id, item}] =
      for {id, item} <- spec.scenarios,
          item.selection.tags["scenario"] == "Reject an expired reading",
          do: {id, item}

    base = %{gaps: [id], met: ["package.minimum"]}
    feedback = [%{lost_checks: ["package.minimum"]}]
    files = %{item.file => item.sha256}
    request = Specs.prompt(spec, base, feedback) |> Codex.prepare(".", files, [item.file])

    assert request.target == id
    assert request.allowed == ["lib/**/*.ex"]
    assert request.verify == ["mix", "test", item.active]
    assert request.prompt =~ File.read!("test/plumbline/specs/assessment.md")
    assert request.prompt =~ "Scenario Reject an expired reading"
    assert request.prompt =~ File.read!(item.file)
    assert request.prompt =~ "Previous passes " <> JSON.encode!(base.met)
    assert request.prompt =~ "Feedback " <> JSON.encode!(feedback)

    [instructions, _sources] =
      String.split(request.prompt, "--- test/plumbline/specs/assessment.md ---", parts: 2)

    assert instructions =~ "Plumbline runs the focused test"
    assert instructions =~ "lib/**/*.ex only"
    assert instructions =~ "empty files array"
    refute instructions =~ "Add meaningful assertions"
    refute instructions =~ "Run `mix"
  end
end
