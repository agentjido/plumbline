defmodule Plumbline.EvidenceHelper do
  @moduledoc false
  alias Plumbline.{API, Evidence, Ladder, Plan}
  alias Plumbline.Contract.Observation
  alias Plumbline.Plugins.Doctor

  defmodule Custom do
    @moduledoc "Standalone project check for repair ordering tests."
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: {["custom"], "custom check"}
  end

  defmodule Lint do
    @moduledoc "Standalone lint check for repair ordering tests."
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: {["lint"], "lint check"}
  end

  def assess(plan, failures, percent, lock \\ nil) do
    Ladder.evaluate(
      plan,
      {:measured, results(plan, failures, percent)},
      lock,
      API.contracts(lock[:api], [])
    )
  end

  def record(failures, percent, details \\ []) do
    plan = Plan.current()
    Evidence.save(Evidence.fingerprint(plan), results(plan, failures, percent, details))
  end

  def results(plan, failures, percent, details \\ []) do
    ids = Enum.map(Plan.executions(plan), & &1.id)

    for id <- Enum.uniq(failures ++ ids) do
      metrics = if id == "coverage" and percent != nil, do: %{line_percent: percent}, else: %{}
      findings = if id == "doctor", do: Doctor.findings(details), else: []
      status = if id in failures, do: 1, else: 0
      Observation.result(id, status, %Observation{metrics: metrics, findings: findings})
    end
  end
end
