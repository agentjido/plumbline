defmodule Plumbline.Contracts.Prompts.ScenarioKeepTheConsumerTestIndependentTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.Plugins.LLM.Trials

  scenario "Prompt behavior", "Keep the consumer test independent" do
    target = Trials.target!("custom_plugin")
    prompts = Trials.prompts(target)

    for text <- [prompts["readme"], prompts["rules"]] do
      assert text =~ "Use the task as the spec"
      assert text =~ File.read!(target.task)
      refute text =~ "defmodule Plumbline.Evals.CustomPlugin.Reference"
      refute text =~ "defmodule Plumbline.Evals.CustomPlugin.AcceptanceTest"
    end

    refute prompts["readme"] =~ "--- usage-rules.md ---"
    assert prompts["rules"] =~ "--- usage-rules.md ---"
  end
end
