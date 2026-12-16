defmodule Plumbline.Ladder do
  @moduledoc """
  Measure consecutive standards and classify failures against the approved lock.
  Repair suggestions use the same order as the standards.
  """

  alias Plumbline.API
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugins.Xref
  alias Plumbline.Practices
  alias Plumbline.Repairs
  alias Plumbline.Standards

  @type report :: %{
          api: API.contracts(),
          plan: Plan.t(),
          practices: [map()],
          state: :measured | :stale | :unmeasured,
          measured: atom() | nil,
          protected: atom() | nil,
          standards: [{atom(), String.t(), :unknown | [String.t()]}],
          floor: 90..100 | nil,
          failures: [String.t()],
          advisories: [String.t()],
          coverage: number() | nil,
          next: String.t(),
          suggestions: [String.t()]
        }

  @type measurement :: {:measured | :stale | :unmeasured, [String.t()], number() | nil}

  @doc "Evaluate a plan without API files. A lock that requires them still detects their absence."
  @spec assess(Plan.t(), measurement(), Lock.t() | nil, [String.t()]) :: report()
  def assess(plan, measurement, lock, doctor \\ []) do
    assess(plan, measurement, lock, doctor, API.contracts(lock[:api], []))
  end

  @doc "Evaluate fresh or recorded measurements using the supplied API inspection."
  @spec assess(Plan.t(), measurement(), Lock.t() | nil, [String.t()], API.contracts()) :: report()
  def assess(plan, {state, failed, pct}, lock, doctor, contracts) do
    protected = lock[:through]
    floor = lock[:floor]
    checks = Map.new(plan, fn {name, _, check} -> {name, check} end)
    api = Map.put(contracts, :result, api_result(state, checks[:api], failed))
    inputs = %{checks: checks, plan: plan, failed: failed, pct: pct, floor: floor, doctor: doctor}
    steps = Enum.map(Standards.ordered(), &assess_standard(&1, state, inputs))
    measured = measured(steps, nil)

    {advisories, required} = Enum.split_with(failed, &Standards.advisory?(&1, protected))
    errors = required |> protect(state, protected, measured) |> protect_api(api, state)

    %{
      api: api,
      plan: plan,
      practices: Practices.rows(plan, state, failed),
      measured: measured,
      standards: steps,
      state: state,
      coverage: pct,
      floor: floor,
      protected: protected,
      failures: errors,
      advisories: advisories
    }
    |> with_suggestions()
  end

  defp measured([{id, _, []} | rest], _), do: measured(rest, id)
  defp measured(_, through), do: through

  defp assess_standard(entry, :measured, inputs) do
    problems =
      for {key, task, _} = check <- entry.checks,
          reason = issue(key, inputs) || if(task in inputs.failed, do: :failed),
          problem <- Repairs.describe(check, reason, inputs.doctor),
          uniq: true do
        problem
      end

    {entry.id, entry.title, problems}
  end

  defp assess_standard(entry, _, _), do: {entry.id, entry.title, :unknown}

  defp issue(:unused_deps, inputs) do
    if List.keyfind(inputs.plan, :unused_deps, 0) == {:unused_deps, ".plumbline.exs", nil},
      do: :disabled
  end

  defp issue(:xref, inputs) do
    if inputs.checks[:xref] != Xref.check(), do: :policy
  end

  defp issue(:credo, inputs) do
    unless match?({["credo", "--strict"], _}, inputs.checks[:credo]), do: :policy
  end

  defp issue(:coverage, inputs) do
    check = inputs.checks[:coverage]
    minimum = max(inputs.floor || 90, threshold(check))

    cond do
      is_nil(check) -> :disabled
      is_nil(inputs.pct) -> :missing_total
      inputs.pct < minimum -> {:below, inputs.pct, minimum}
      true -> nil
    end
  end

  defp issue(:doctor, %{checks: %{doctor: {["doctor", "--config-file", ".doctor.exs" | _], _}}}),
    do: :policy

  defp issue(key, _) when key in [:maintainability, :package_rules, :inventory], do: nil

  defp issue(key, inputs) do
    if is_nil(inputs.checks[key]), do: :disabled
  end

  defp threshold({["plumbline.coverage", value], _}) do
    {number, ""} = Float.parse(value)
    if number == trunc(number), do: trunc(number), else: number
  end

  defp threshold(_), do: 90

  defp api_result(:measured, {_, _}, failed) do
    if "api" in failed, do: :failed, else: :passed
  end

  defp api_result(_, _, _), do: :unverified

  defp protect_api(failed, %{status: :changed}, _), do: failed ++ ["api.lock"]

  defp protect_api(failed, %{status: :protected, result: :unverified}, :measured),
    do: failed ++ ["api"]

  defp protect_api(failed, _, _), do: failed

  defp protect(failed, :measured, protected, measured) do
    if Standards.covers?(measured, protected), do: failed, else: failed ++ ["standard.lock"]
  end

  defp protect(failed, _, _, _), do: failed

  defp with_suggestions(report) do
    actions = Repairs.suggestions(report)
    Map.merge(report, %{next: List.first(actions, "No repairs needed."), suggestions: actions})
  end
end
