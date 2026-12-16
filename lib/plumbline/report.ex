defmodule Plumbline.Report do
  @moduledoc "Present an assessment in the public report shape, including independent API protection."

  alias Plumbline.API
  alias Plumbline.Credo
  alias Plumbline.Plan
  alias Plumbline.Plugin.Observation
  alias Plumbline.Plugins.Coverage
  alias Plumbline.Plugins.Doctor
  alias Plumbline.Practices
  alias Plumbline.Repairs

  @type t :: %{
          api: API.contracts(),
          observations: %{String.t() => Plumbline.Plugin.Observation.result()},
          plan: Plan.t(),
          practices: [map()],
          state: :measured | :stale | :unmeasured,
          measured: atom() | nil,
          protected: atom() | nil,
          summaries: %{atom() => String.t()},
          standards: [{atom(), String.t(), :unknown | [String.t()]}],
          floor: 90..100 | nil,
          failures: [String.t()],
          advisories: [String.t()],
          coverage: number() | nil,
          next: String.t(),
          suggestions: [String.t()]
        }

  @type measurement :: {:measured | :stale | :unmeasured, [String.t()], number() | nil}

  @doc "Show a configured minimum when a check provides it."
  @spec progress(Plan.execution()) :: String.t()
  def progress(%{id: "coverage", spec: %{settings: %{threshold: value}}}),
    do: " · minimum #{value}%"

  def progress(_), do: ""

  @doc "Keep the legacy display file separate from evidence used for assessment."
  @spec record(Observation.result()) :: :ok
  def record(%{id: "coverage", metrics: values}), do: Coverage.display(values["line_percent"])
  def record(_), do: :ok

  @doc "Convert the original in-memory assessment arguments for existing callers."
  @spec legacy(measurement(), [String.t()]) :: Plumbline.Evidence.measurement()
  def legacy({state, failures, percent}, details) do
    ids = failures ++ if(percent, do: ["coverage"], else: [])

    rows =
      for id <- Enum.uniq(ids) do
        metrics =
          if id == "coverage" and not is_nil(percent), do: %{line_percent: percent}, else: %{}

        findings = if id == "doctor", do: Doctor.findings(details), else: []
        status = if id in failures, do: 1, else: 0
        Observation.result(id, status, %Observation{metrics: metrics, findings: findings})
      end

    {state, rows}
  end

  @doc "Complete the report with application policy and compatibility fields."
  @spec complete(map(), API.contracts()) :: t()
  def complete(assessment, contracts) do
    %{state: state, plan: plan, failures: failures, observations: rows} = assessment

    api_check =
      case List.keyfind(plan, :api, 0) do
        {_, _, command} -> command
        nil -> nil
      end

    api = Map.put(contracts, :result, api_result(state, api_check, failures))

    {standards, summaries} = Enum.map_reduce(assessment.standards, %{}, &standard/2)

    report =
      Map.merge(assessment, %{
        standards: standards,
        summaries: summaries,
        api: api,
        failures: protect_api(failures, api, state),
        coverage: get_in(rows, ["coverage", :metrics, "line_percent"]),
        practices: Practices.rows(plan, state, failures ++ assessment.advisories)
      })

    actions = Repairs.suggestions(report)
    Map.merge(report, %{next: List.first(actions, "No repairs needed."), suggestions: actions})
  end

  defp standard({_, _, :unknown} = entry, summaries), do: {entry, summaries}

  defp standard({id, title, groups}, summaries) do
    text = Enum.map_join(groups, " ", &summary/1)
    actions = Enum.flat_map(groups, &elem(&1, 1)) |> Enum.uniq()
    {{id, title, actions}, Map.put(summaries, id, text)}
  end

  defp summary({"doctor", actions}), do: Doctor.summary(actions)
  defp summary({_, actions}), do: Enum.join(actions, " ")

  @doc "Present the public command or contribution and its selection reason."
  @spec describe(Plan.entry(), t()) :: String.t()
  def describe({key, reason, nil}, _), do: "  off  #{label(key)} #{reason}#{pack_name(key)}"

  def describe({key, reason, {:credo, _, rules}}, _),
    do: "  on   #{label(key)} #{Credo.description(rules)} · #{reason}#{pack_name(key)}"

  def describe({key, reason, {_, text}}, report) do
    detail = if key == :coverage, do: " · #{Coverage.summary(report)}", else: ""
    "  on   #{label(key)} #{text} · #{reason}#{detail}"
  end

  defp label(key), do: key |> inspect() |> String.trim_leading(":") |> String.pad_trailing(17)
  defp pack_name(:maintainability), do: " · #{Credo.label(:maintainability)}"
  defp pack_name(_), do: ""

  @doc "Return the original agent fields and normalized, source-specific observations."
  @spec agent(t()) :: map()
  def agent(report) do
    report
    |> Map.take([:state, :measured, :coverage, :advisories, :failures, :next, :observations])
    |> Map.put(:steps, report.practices)
  end

  defp api_result(:measured, {_, _}, failed) do
    if "api" in failed, do: :failed, else: :passed
  end

  defp api_result(_, _, _), do: :unverified

  defp protect_api(failed, %{status: :changed}, _), do: failed ++ ["api.lock"]

  defp protect_api(failed, %{status: :protected, result: :unverified}, :measured),
    do: failed ++ ["api"]

  defp protect_api(failed, _, _), do: failed
end
