defmodule Plumbline.Repairs do
  @moduledoc "Describe assessment gaps and order the actions for reports and climb."

  alias Plumbline.Standards

  @type reason :: :disabled | :policy | :missing_total | {:below, number(), number()} | :failed

  @doc "Describe the unmet requirement or show the check's specific findings."
  @spec describe(Standards.check(), reason(), [String.t()]) :: [String.t()]
  def describe({:doctor, _, _}, :failed, [_ | _] = findings), do: findings
  def describe({_, _, repair}, :failed, _), do: [repair]
  def describe({key, _, _}, reason, _), do: [message(key, reason)]

  defp message(:unused_deps, :disabled), do: "Enable the unused dependency check."
  defp message(key, :disabled), do: "Enable #{key}."
  defp message(:xref, :policy), do: "Enable xref with zero compile-connected cycles."
  defp message(:credo, :policy), do: "Enable strict Credo."
  defp message(:doctor, :policy), do: "Use the standard Doctor policy to verify documentation."

  defp message(:coverage, :missing_total),
    do: "Check mix test and rerun mix plumbline.ci for a coverage total."

  defp message(:coverage, {:below, pct, minimum}),
    do: "Raise coverage from #{pct}% to at least #{minimum}%."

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

  defp plugin_action(name) do
    case List.keyfind(Standards.tools(), name, 1) do
      {_, _, repair} -> repair
      nil -> "Fix #{name} and run mix plumbline.ci."
    end
  end
end
