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

  @doc "Evaluate the same plan against fresh or recorded CI measurements."
  @spec assess(Plan.t(), {atom(), [String.t()], number() | nil}, Lock.t() | nil, [
          String.t()
        ]) :: report()
  def assess(plan, {state, failed, pct}, lock, doctor \\ []) do
    protected = lock[:through]
    floor = lock[:floor]
    checks = Map.new(plan, fn {name, _, check} -> {name, check} end)
    api = Map.put(API.contracts(lock[:api]), :result, api_result(state, checks[:api], failed))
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
      for {key, task, repair} <- entry.checks,
          problem <- issue(key, inputs) || repairs(task, repair, inputs),
          uniq: true do
        problem
      end

    {entry.id, entry.title, problems}
  end

  defp assess_standard(entry, _, _), do: {entry.id, entry.title, :unknown}

  defp repairs(task, repair, inputs) do
    cond do
      task not in inputs.failed -> []
      task == "doctor" and inputs.doctor != [] -> inputs.doctor
      true -> [repair]
    end
  end

  defp issue(:unused_deps, inputs) do
    if List.keyfind(inputs.plan, :unused_deps, 0) == {:unused_deps, ".plumbline.exs", nil},
      do: ["Enable the unused dependency check."]
  end

  defp issue(:xref, inputs) do
    if inputs.checks[:xref] != Xref.check(),
      do: ["Enable xref with zero compile-connected cycles."]
  end

  defp issue(:credo, inputs) do
    unless match?({["credo", "--strict"], _}, inputs.checks[:credo]), do: ["Enable strict Credo."]
  end

  defp issue(:coverage, inputs) do
    check = inputs.checks[:coverage]
    minimum = max(inputs.floor || 90, threshold(check))

    cond do
      is_nil(check) -> ["Enable coverage."]
      is_nil(inputs.pct) -> ["Check mix test and rerun mix plumbline.ci for a coverage total."]
      inputs.pct < minimum -> ["Raise coverage from #{inputs.pct}% to at least #{minimum}%."]
      true -> nil
    end
  end

  defp issue(:doctor, %{checks: %{doctor: {["doctor", "--config-file", ".doctor.exs" | _], _}}}),
    do: ["Use the standard Doctor policy to verify documentation."]

  defp issue(key, _) when key in [:maintainability, :package_rules, :inventory], do: nil

  defp issue(key, inputs) do
    if is_nil(inputs.checks[key]), do: ["Enable #{key}."]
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
    actions = report |> suggestions() |> Enum.uniq()
    Map.merge(report, %{next: List.first(actions, "No repairs needed."), suggestions: actions})
  end

  defp suggestions(%{state: state, api: %{status: :changed} = api}) when state != :measured,
    do: api_actions(api)

  defp suggestions(%{state: state}) when state != :measured,
    do: ["Run mix plumbline.ci to measure this revision."]

  defp suggestions(report) do
    repairs =
      for {_, title, issues} <- report.standards, action <- issues do
        "#{title} · #{action}"
      end

    steps =
      for %{status: :fail, step: step, run: run} <- report.practices,
          step != "api",
          do: "Inspect #{step} with #{run}."

    api_actions(report.api) ++ plugin_actions(report.failures) ++ repairs ++ steps
  end

  defp api_actions(%{status: :changed}), do: ["Restore the approved API tests or request review."]

  defp api_actions(%{status: :protected, result: :unverified}),
    do: ["Restore the API check and run mix plumbline.ci."]

  defp api_actions(%{result: :failed}), do: ["Review the API diff with mix test test/plumbline."]
  defp api_actions(_), do: []

  defp plugin_actions(failures) do
    steps = Enum.map(Standards.practices(), fn {key, _} -> to_string(key) end)

    for name <- failures,
        name not in steps,
        name not in ~w(api api.lock standard.lock),
        is_nil(Standards.owner(name)) do
      plugin_action(name)
    end
  end

  defp plugin_action("ex_dna"),
    do: "Inspect duplicate blocks with mix ex_dna --max-clones 0."

  defp plugin_action("covenant.check"),
    do: "Trace missing or failing obligation IDs with mix covenant.check."

  defp plugin_action("reach.check"),
    do: "Inspect forbidden dependencies with mix reach.check --arch."

  defp plugin_action(name), do: "Fix #{name} and run mix plumbline.ci."
end
