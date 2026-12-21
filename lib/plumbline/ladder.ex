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

  @doc "Assess observations without behavior files. A protected digest still requires them."
  @spec evaluate(Plan.t(), Evidence.measurement(), Lock.t() | nil, API.contracts()) :: report()
  def evaluate(plan, measurement, lock, api),
    do: evaluate(plan, measurement, lock, api, API.contracts(lock[:behavior], []))

  @doc "Classify the same observations for a fresh run or a saved assessment."
  @spec evaluate(
          Plan.t(),
          Evidence.measurement() | {:required, [Plumbline.Contract.Observation.result()]},
          Lock.t() | nil,
          API.contracts(),
          API.contracts()
        ) :: report()
  def evaluate(plan, {mode, rows}, lock, api, behavior) do
    state = if mode == :required, do: :measured, else: mode
    {results, history} = if state == :measured, do: {rows, []}, else: {[], rows}
    observations = Map.new(results, &{&1.id, &1})
    failed = for row <- results, row.exit_code != 0, do: row.id
    protected = lock[:through]
    entries = Map.new(plan, fn {key, source, check} -> {key, {source, check}} end)
    inputs = %{entries: entries, observations: observations, floor: lock[:floor]}
    steps = Enum.map(levels(mode, protected), &assess_standard(&1, state, inputs))
    measured = measured(steps, nil)

    {advisories, required} =
      Enum.split_with(failed, &Standards.advisory?(observations[&1], protected))

    changes = Lock.changes(lock, Lock.policy(plan, protected))

    statuses =
      for {key, _} <- Standards.practices() do
        {key, status(entries[key], observations[to_string(key)])}
      end

    api = Map.put(api, :result, result(Keyword.fetch!(statuses, :api)))
    behavior = Map.put(behavior, :result, result(Keyword.fetch!(statuses, :obligations)))

    failures =
      protect(required, state, protected, measured, changes) ++
        contract_failures(api, state, "api.lock", "api") ++
        contract_failures(behavior, state, "behavior.lock", "obligations")

    %{
      api: api,
      behavior: behavior,
      practices: statuses,
      plan: plan,
      state: state,
      measured: measured,
      standards: steps,
      observations: observations,
      lock: lock,
      policy_changes: changes,
      floor: lock[:floor],
      protected: protected,
      failures: failures,
      advisories: advisories
    }
    |> Report.complete(history)
  end

  # A partial run cannot establish a standard that it did not check.
  defp levels(:required, protected) do
    Enum.take_while(Standards.ordered(), &Standards.covers?(protected, &1.id))
  end

  defp levels(_, _), do: Standards.ordered()

  defp status({_, %Spec{}}, nil), do: :unverified
  defp status({_, %Spec{}}, %{exit_code: 0}), do: :pass
  defp status({_, %Spec{}}, _), do: :fail
  defp status(_, _), do: :off

  defp result(:pass), do: :passed
  defp result(:fail), do: :failed
  defp result(_), do: :unverified

  defp contract_failures(%{status: :changed}, _, lock, _), do: [lock]

  defp contract_failures(%{status: :protected, result: :unverified}, :measured, _, check),
    do: [check]

  defp contract_failures(_, _, _, _), do: []

  @doc "Return the provider's policy gap or a missing mandatory check."
  @spec gap(atom(), {String.t(), Spec.t() | nil} | nil, map() | nil, number() | nil) ::
          String.t() | nil
  def gap(key, entry, result, floor) do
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

  defp protect(failed, state, protected, measured, changes) do
    if changes != [] or (state == :measured and not Standards.covers?(measured, protected)),
      do: failed ++ ["standard.lock"],
      else: failed
  end
end
