defmodule Plumbline.Contracts.Prompts.ScenarioReviewTheEvidenceForEachRuleTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.Plugins.LLM.{Question, Trials}

  scenario "Prompt behavior", "Review the evidence for each rule" do
    target = Trials.target!("assessment_alignment")
    text = Question.prompts(target, [])["question"]

    for path <- [
          "test/plumbline/specs/assessment.md",
          "test/plumbline/features/assessment.feature",
          "lib/plumbline/measurement.ex",
          "lib/plumbline/assessment.ex",
          "lib/plumbline/result.ex"
          | Path.wildcard("test/plumbline/contracts/assessment/*_test.exs")
        ] do
      assert text =~ "--- #{path} ---"
    end

    assert text =~ "The required minimum is 90%"
    assert text =~ "Scenario: Reject an expired reading"
    assert text =~ "assert Plumbline.met?(fresh)"
    assert text =~ "defmodule Plumbline.Result"
    assert text =~ "Do not edit files"
    assert text =~ "counterexample"
    assert text =~ "independent check"
    refute text =~ "--- README.md ---"
  end
end
