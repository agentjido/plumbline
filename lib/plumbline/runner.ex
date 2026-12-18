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

  @doc "Resolve the project again after executing checks to detect changed inputs."
  @spec run(function()) :: Ladder.report()
  def run(command), do: verbose(&Plan.current/0, command)

  @doc "Assess an explicitly supplied plan with the same input checks."
  @spec run(Plan.t(), function()) :: Ladder.report()
  def run(plan, command), do: verbose(fn -> plan end, command)

  defp verbose(resolve, command) do
    {report, _} =
      assess(resolve, fn checks, lock ->
        {Enum.map(checks, &check(&1, command, lock[:through])), nil}
      end)

    report
  end

  @doc "Verify and save the measurements once. Keep display details out of the evidence."
  @spec assess((-> Plan.t()), ([Plan.execution()], Lock.t() | nil -> {[result()], data})) ::
          {Ladder.report(), data}
        when data: term()
  def assess(resolve, execute) do
    plan = resolve.()
    checks = Plan.executions(plan)
    if checks == [], do: Mix.raise("No Plumbline checks are enabled.")

    lock = Lock.read()
    inputs = Evidence.manifest(plan)
    key = Evidence.fingerprint(plan, inputs)
    {results, details} = execute.(checks, lock)
    Evidence.verify!(plan, inputs, lock, resolve)
    Evidence.save(key, results)

    report =
      Ladder.evaluate(
        plan,
        {:measured, results},
        lock,
        API.contracts(lock[:api]),
        Behavior.contracts(lock[:behavior])
      )

    {report, details}
  end

  @spec check(Plan.execution(), function(), atom() | nil) :: result()
  defp check(%{id: name} = item, command, protected) do
    advisory = Standards.advisory?(name, protected)
    label = if advisory, do: "#{name} · advisory", else: name
    Mix.shell().info("Plumbline · #{label}#{Report.progress(item)}")
    result = Executor.run(item, command)

    if result.exit_code != 0 do
      verdict = if Standards.advisory?(result, protected), do: "advisory", else: "failed"
      Mix.shell().info("Plumbline · #{name} #{verdict} (check exit #{result.exit_code})")
    end

    result
  end
end
