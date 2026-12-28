defmodule Plumbline.Contracts.Prompts.ScenarioDistinguishMissingEvidenceFromDriftTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Recommendation, Standard}

  scenario "Prompt behavior", "Distinguish missing evidence from drift" do
    standard =
      Standard.new!("package", [
        Check.new!("minimum", "coverage", min: 90)
      ])

    next = fn facts ->
      standard |> Plumbline.assess(facts) |> Recommendation.gaps(standard, nil) |> hd()
    end

    missing = next.(%{})
    assert missing["action"] == :investigate
    assert missing["prompt"] =~ "Restore the measurement"
    refute missing["prompt"] =~ "Fix its cause"

    failure = next.(%{"coverage" => 89})
    assert failure["prompt"] =~ "required check package.minimum"
    assert failure["prompt"] =~ "mix plumbline --only minimum"
    assert failure["prompt"] =~ "Fix its cause"

    passing = Plumbline.assess(standard, %{"coverage" => 90})
    assert Recommendation.gaps(passing, standard, nil) == []
  end
end
