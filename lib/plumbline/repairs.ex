defmodule Plumbline.Repairs do
  @moduledoc "Describe assessment gaps and order the actions for reports and climb."

  alias Plumbline.Standards

  @doc "Prefer a policy correction, then the finding's repair, then standard guidance."
  @spec actions_for(map() | nil, String.t(), String.t() | nil) :: [String.t()]
  def actions_for(_, _, gap) when is_binary(gap), do: [gap]
  def actions_for(nil, _, _), do: []
  def actions_for(%{exit_code: 0}, _, _), do: []
  def actions_for(%{findings: []}, fallback, _), do: [fallback]

  def actions_for(%{findings: findings}, fallback, _),
    do: Enum.uniq(Enum.map(findings, &(&1["repair"] || fallback)))

  @doc "Prioritize contract and standalone checks before standard and practice repairs."
  @spec suggestions(map()) :: [String.t()]
  def suggestions(report) do
    policy = for change <- report.policy_changes, do: "#{change}. Restore it or request review."
    Enum.uniq(policy ++ actions(report))
  end

  defp actions(%{state: state} = report) when state != :measured do
    cond do
      report.api.status == :changed -> api_actions(report.api)
      report.behavior.status == :changed -> behavior_actions(report.behavior)
      true -> ["Run mix plumbline.ci to measure this revision."]
    end
  end

  defp actions(report) do
    {required, later} =
      Enum.split_with(report.standards, fn {level, _, _} ->
        is_nil(report.protected) or Standards.covers?(report.protected, level) or
          Enum.any?(report.failures, &(Standards.owner(&1) == level))
      end)

    required_actions(report, required) ++ standard_actions(later)
  end

  @doc "List independent standard repairs that can proceed during contract review."
  @spec standard_actions([{atom(), String.t(), [String.t()]}]) :: [String.t()]
  def standard_actions(standards) do
    for {_, title, issues} <- standards, action <- issues, do: "#{title} · #{action}"
  end

  defp required_actions(report, standards) do
    repairs = standard_actions(standards)

    failed = Enum.filter(report.practices, &(&1.status == :fail and &1.step != "api"))

    {specific, remaining} =
      Enum.split_with(failed, fn %{step: step} ->
        Enum.any?(report.observations[step].findings, & &1["repair"])
      end)

    api_actions(report.api) ++
      behavior_actions(report.behavior) ++
      practice_actions(specific, report) ++
      plugin_actions(report) ++ repairs ++ practice_actions(remaining, report)
  end

  defp practice_actions(steps, report) do
    Enum.flat_map(steps, fn %{step: step, run: run} ->
      actions_for(report.observations[step], "Inspect #{step} with #{run}.", nil)
    end)
  end

  defp api_actions(%{status: :changed}), do: ["Restore the approved API tests or request review."]

  defp api_actions(%{status: :protected, result: :unverified}),
    do: ["Restore the API check and run mix plumbline.ci."]

  defp api_actions(%{result: :failed}), do: ["Review the API diff with mix test test/plumbline."]
  defp api_actions(_), do: []

  @doc "Explain a behavior lock failure even when the obligations check did not run."
  @spec behavior_actions(Plumbline.API.contracts()) :: [String.t()]
  def behavior_actions(%{status: :changed}),
    do: ["Restore the approved behavior files or request maintainer review."]

  def behavior_actions(%{status: :protected, result: :unverified}),
    do: ["Restore the obligations check and run mix plumbline.ci."]

  def behavior_actions(_), do: []

  defp plugin_actions(report) do
    steps = Enum.map(report.practices, & &1.step)

    for name <- report.failures,
        name not in steps,
        name not in ~w(api.lock behavior.lock standard.lock),
        is_nil(Standards.owner(name)),
        action <- actions_for(report.observations[name], plugin_action(name), nil),
        do: action
  end

  defp plugin_action(name) do
    case List.keyfind(Standards.tools(), name, 1) do
      {_, _, repair} -> repair
      nil -> "Fix #{name} and run mix plumbline.ci."
    end
  end
end
