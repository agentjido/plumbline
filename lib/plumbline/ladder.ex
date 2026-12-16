defmodule Plumbline.Ladder do
  @moduledoc "Measure consecutive standards and classify failures against the approved lock."

  alias Plumbline.API
  alias Plumbline.Evidence
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Repairs
  alias Plumbline.Report
  alias Plumbline.Standards

  @type report :: Report.t()

  @doc "Classify the same observations for a fresh run or a saved assessment."
  @spec evaluate(Plan.t(), Evidence.measurement(), Lock.t() | nil, API.contracts()) :: report()
  def evaluate(plan, {state, rows}, lock, contracts) do
    {results, history} = if state == :measured, do: {rows, []}, else: {[], rows}
    observations = Map.new(results, &{&1.id, &1})
    failed = for row <- results, row.exit_code != 0, do: row.id
    protected = lock[:through]
    entries = Map.new(plan, fn {key, source, check} -> {key, {source, check}} end)
    inputs = %{entries: entries, observations: observations, floor: lock[:floor]}
    steps = Enum.map(Standards.ordered(), &assess_standard(&1, state, inputs))
    measured = measured(steps, nil)
    {advisories, required} = Enum.split_with(failed, &Standards.advisory?(&1, protected))

    %{
      plan: plan,
      state: state,
      measured: measured,
      standards: steps,
      observations: observations,
      floor: lock[:floor],
      protected: protected,
      failures: protect(required, state, protected, measured),
      advisories: advisories
    }
    |> Report.complete(contracts, history)
  end

  defp measured([{id, _, []} | rest], _), do: measured(rest, id)
  defp measured(_, through), do: through

  defp assess_standard(entry, :measured, inputs) do
    problems =
      for {key, id, fallback} <- entry.checks,
          result <- [inputs.observations[id]],
          actions =
            Repairs.actions_for(
              result,
              fallback,
              Standards.gap(key, inputs.entries[key], result, inputs.floor)
            ),
          actions != [] do
        {id, actions}
      end

    {entry.id, entry.title, problems}
  end

  defp assess_standard(entry, _, _), do: {entry.id, entry.title, :unknown}

  defp protect(failed, :measured, protected, measured) do
    if Standards.covers?(measured, protected), do: failed, else: failed ++ ["standard.lock"]
  end

  defp protect(failed, _, _, _), do: failed
end
