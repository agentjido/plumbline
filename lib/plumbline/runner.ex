defmodule Plumbline.Runner do
  @moduledoc "Run checks in isolated Mix processes and record local measurements."

  alias Plumbline.API
  alias Plumbline.Behavior
  alias Plumbline.Evidence
  alias Plumbline.Executor
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Report
  alias Plumbline.Standards

  @type result :: Plumbline.Contract.Observation.result()

  @doc "Run all checks in the resolved plan, then assess the package against the ladder."
  @spec run(Plan.t(), function()) :: Ladder.report()
  def run(plan, command) do
    checks = Plan.executions(plan)
    if checks == [], do: Mix.raise("No Plumbline checks are enabled.")

    lock = Lock.read()
    key = Evidence.fingerprint(plan)
    results = Enum.map(checks, &check(&1, command, lock[:through]))
    Evidence.save(key, results)

    Ladder.evaluate(
      plan,
      {:measured, results},
      lock,
      API.contracts(lock[:api]),
      Behavior.contracts(lock[:behavior])
    )
  end

  @spec check(Plan.execution(), function(), atom() | nil) :: result()
  defp check(%{id: name} = item, command, protected) do
    advisory = Standards.advisory?(name, protected)
    label = if advisory, do: "#{name} · advisory", else: name
    Mix.shell().info("Plumbline · #{label}#{Report.progress(item)}")
    result = Executor.run(item, command)

    if result.exit_code != 0 do
      verdict = if advisory, do: "advisory", else: "failed"
      Mix.shell().info("Plumbline · #{name} #{verdict} (check exit #{result.exit_code})")
    end

    result
  end
end
