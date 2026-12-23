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
  def run(command \\ &System.cmd/3), do: verbose(&Plan.current/0, command, :all)

  @doc "Run only the locked standard and independent checks. Without a lock run everything."
  @spec run_required(function()) :: Ladder.report()
  def run_required(command), do: verbose(&Plan.current/0, command, :required)

  @doc "Assess an explicitly supplied plan with the same input checks."
  @spec run(Plan.t(), function()) :: Ladder.report()
  def run(plan, command), do: verbose(fn -> plan end, command, :all)

  defp verbose(resolve, command, scope) do
    {report, _} =
      measure(resolve, scope, fn checks, lock ->
        {Enum.map(checks, &check(&1, command, lock[:through])), nil}
      end)

    report
  end

  @doc "Verify and save the measurements once. Keep display details out of the evidence."
  @spec assess((-> Plan.t()), ([Plan.execution()], Lock.t() | nil -> {[result()], data})) ::
          {Ladder.report(), data}
        when data: term()
  def assess(resolve, execute), do: measure(resolve, :all, execute)

  defp measure(resolve, scope, execute) do
    plan = resolve.()
    lock = Lock.read()
    all = Plan.executions(plan)
    checks = select_checks(all, scope, lock[:through])
    if checks == [], do: Mix.raise("No Plumbline checks are enabled.")

    # Verify the entire plan, even when the caller requests a subset.
    inputs = Evidence.manifest(plan)
    key = if checks == all, do: Evidence.fingerprint(plan, inputs)
    {results, details} = execute.(checks, lock)
    Evidence.verify!(plan, inputs, lock, resolve)

    measurement =
      if checks == all do
        Evidence.save(key, results)
        {:measured, results}
      else
        {:required, results}
      end

    {evaluate(plan, measurement, lock), details}
  end

  @doc "Read the last matching measurements without running checks."
  @spec report() :: Ladder.report()
  def report do
    plan = Plan.current()
    evaluate(plan, Evidence.read(plan), Lock.read())
  end

  defp evaluate(plan, measurement, lock) do
    Ladder.evaluate(
      plan,
      measurement,
      lock,
      API.contracts(lock[:api]),
      Behavior.contracts(lock[:behavior])
    )
  end

  defp select_checks(checks, :all, _), do: checks

  defp select_checks(checks, :required, through) do
    Enum.reject(checks, &Standards.advisory?(&1.id, through))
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
