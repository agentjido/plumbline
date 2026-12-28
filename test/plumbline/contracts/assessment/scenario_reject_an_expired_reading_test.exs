defmodule Plumbline.Contracts.Assessment.ScenarioRejectAnExpiredReadingTest do
  use Plumbline.BehaviorCase, async: true
  alias Plumbline.{Check, Standard}

  scenario "Package assessment", "Reject an expired reading" do
    standard =
      Standard.new!("package", [
        Check.new!("minimum", "coverage", min: 90),
        Check.new!("goal", "coverage", min: 95, required: false)
      ])

    expiry = ~U[2026-01-01 12:00:00Z]
    evidence = %{"coverage" => %{expires_at: expiry}}

    assess = fn offset ->
      Plumbline.assess(standard, %{"coverage" => 100},
        at: DateTime.add(expiry, offset, :second),
        evidence: evidence
      )
    end

    fresh = assess.(-1)
    assert Plumbline.passed?(fresh)
    assert Plumbline.met?(fresh)
    assert [%{actual: 100}, %{actual: 100}] = fresh.results

    for offset <- [0, 1] do
      expired = assess.(offset)
      refute Plumbline.passed?(expired)
      assert [minimum, goal] = expired.results

      for row <- [minimum, goal] do
        assert %{status: :unknown, reason: :stale_evidence, actual: nil} = row
      end
    end
  end
end
