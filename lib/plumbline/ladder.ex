defmodule Plumbline.Ladder do
  @moduledoc "Measure consecutive standards and classify failures against the approved lock."

  alias Plumbline.API
  alias Plumbline.Catalog
  alias Plumbline.Contract.Spec
  alias Plumbline.Evidence
  alias Plumbline.Lock
  alias Plumbline.Plan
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

    statuses =
      for {key, _} <- Standards.practices() do
        {key, status(entries[key], observations[to_string(key)])}
      end

    api = Map.put(contracts, :result, api_result(Keyword.fetch!(statuses, :api)))
    failures = required |> protect(state, protected, measured) |> protect_api(api, state)

    %{
      api: api,
      practices: statuses,
      plan: plan,
      state: state,
      measured: measured,
      standards: steps,
      observations: observations,
      floor: lock[:floor],
      protected: protected,
      failures: failures,
      advisories: advisories
    }
    |> Report.complete(history)
  end

  defp status({_, %Spec{}}, nil), do: :unverified
  defp status({_, %Spec{}}, %{exit_code: 0}), do: :pass
  defp status({_, %Spec{}}, _), do: :fail
  defp status(_, _), do: :off

  defp api_result(:pass), do: :passed
  defp api_result(:fail), do: :failed
  defp api_result(_), do: :unverified

  defp protect_api(failed, %{status: :changed}, _), do: failed ++ ["api.lock"]

  defp protect_api(failed, %{status: :protected, result: :unverified}, :measured),
    do: failed ++ ["api"]

  defp protect_api(failed, _, _), do: failed

  defp gap(key, entry, result, floor) do
    provider = Catalog.provider(key)

    reason =
      if Code.ensure_loaded?(provider) and function_exported?(provider, :gap, 3),
        do: provider.gap(entry, result, floor)

    if is_nil(reason) and Standards.required?(key) and (is_nil(entry) or is_nil(elem(entry, 1))),
      do: "Enable #{key}.",
      else: reason
  end

  defp measured([{id, _, []} | rest], _), do: measured(rest, id)
  defp measured(_, through), do: through

  defp assess_standard(entry, :measured, inputs) do
    problems =
      for {key, id, fallback} <- entry.checks,
          result <- [inputs.observations[id]],
          gap <- [gap(key, inputs.entries[key], result, inputs.floor)],
          gap != nil or match?(%{exit_code: code} when code != 0, result) do
        {key, result, fallback, gap}
      end

    {entry.id, entry.title, problems}
  end

  defp assess_standard(entry, _, _), do: {entry.id, entry.title, :unknown}

  defp protect(failed, :measured, protected, measured) do
    if Standards.covers?(measured, protected), do: failed, else: failed ++ ["standard.lock"]
  end

  defp protect(failed, _, _, _), do: failed
end
