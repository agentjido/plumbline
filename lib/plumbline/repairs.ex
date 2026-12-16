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

  @doc "Prioritize API and standalone checks before standard and practice repairs."
  @spec suggestions(map()) :: [String.t()]
  def suggestions(report), do: report |> actions() |> Enum.uniq()

  defp actions(%{state: state, api: %{status: :changed} = api}) when state != :measured,
    do: api_actions(api)

  defp actions(%{state: state}) when state != :measured,
    do: ["Run mix plumbline.ci to measure this revision."]

  defp actions(report) do
    repairs =
      for {_, title, issues} <- report.standards, action <- issues do
        "#{title} · #{action}"
      end

    steps =
      for %{status: :fail, step: step, run: run} <- report.practices,
          step != "api",
          do: "Inspect #{step} with #{run}."

    api_actions(report.api) ++ plugin_actions(report) ++ repairs ++ steps
  end

  defp api_actions(%{status: :changed}), do: ["Restore the approved API tests or request review."]

  defp api_actions(%{status: :protected, result: :unverified}),
    do: ["Restore the API check and run mix plumbline.ci."]

  defp api_actions(%{result: :failed}), do: ["Review the API diff with mix test test/plumbline."]
  defp api_actions(_), do: []

  defp plugin_actions(report) do
    steps = Enum.map(Standards.practices(), fn {key, _} -> to_string(key) end)

    for name <- report.failures,
        name not in steps,
        name not in ~w(api api.lock standard.lock),
        is_nil(Standards.owner(name)),
        action <- actions_for(report.observations[name], plugin_action(name), nil) do
      action
    end
  end

  defp plugin_action(name) do
    case List.keyfind(Standards.tools(), name, 1) do
      {_, _, repair} -> repair
      nil -> "Fix #{name} and run mix plumbline.ci."
    end
  end
end
