defmodule Plumbline.Report do
  @moduledoc "Present an assessment in the public report shape, including independent API protection."

  alias Plumbline.API
  alias Plumbline.Catalog
  alias Plumbline.Credo
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugin.Observation
  alias Plumbline.Plugins.Doctor
  alias Plumbline.Repairs
  alias Plumbline.Standards

  @type t :: %{
          optional(:previous_coverage) => number(),
          api: API.contracts(),
          observations: %{String.t() => Observation.result()},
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

  @doc "Show a configured minimum when a check provides it."
  @spec progress(Plan.execution()) :: String.t()
  def progress(%{id: "coverage", spec: %{settings: %{threshold: value}}}),
    do: " · minimum #{value}%"

  def progress(_), do: ""

  @doc "Format the verdict and select guidance without changing the assessment."
  @spec complete(map(), [Observation.result()]) :: t()
  def complete(assessment, history) do
    {standards, summaries} = Enum.map_reduce(assessment.standards, %{}, &standard/2)

    report =
      Map.merge(assessment, %{
        standards: standards,
        summaries: summaries,
        coverage: get_in(assessment.observations, ["coverage", :metrics, "line_percent"]),
        practices: practices(assessment.practices)
      })

    actions = Repairs.suggestions(report)

    report =
      Map.merge(report, %{next: List.first(actions, "No repairs needed."), suggestions: actions})

    case Enum.find(history, &(&1.id == "coverage")) do
      %{metrics: %{"line_percent" => pct}} -> Map.put(report, :previous_coverage, pct)
      _ -> report
    end
  end

  defp standard({_, _, :unknown} = entry, summaries), do: {entry, summaries}

  defp standard({id, title, problems}, summaries) do
    groups =
      for {check, row, fallback, gap} <- problems do
        {check, Repairs.actions_for(row, fallback, gap)}
      end

    text = Enum.map_join(groups, " ", &summary/1)
    actions = Enum.flat_map(groups, &elem(&1, 1)) |> Enum.uniq()
    {{id, title, actions}, Map.put(summaries, id, text)}
  end

  defp summary({"doctor", actions}), do: Doctor.summary(actions)
  defp summary({_, actions}), do: Enum.join(actions, " ")

  @doc "Identify project settings and tools for the human report."
  @spec detected(keyword(), [atom()]) :: [String.t() | atom()]
  def detected(project, deps) do
    files =
      Enum.filter(
        ~w(.plumbline.exs .formatter.exs .credo.exs config/.credo.exs .doctor.exs),
        &File.regular?/1
      )

    settings = for key <- [:dialyzer, :xref], project[key] not in [nil, []], do: "mix.exs #{key}"

    tools = Enum.filter(~w(boundary covenant burnish ragex)a, &(&1 in deps))

    files ++ settings ++ tools
  end

  @doc "Present the public command or contribution and its selection reason."
  @spec describe(Plan.entry(), t()) :: String.t()
  def describe({key, reason, nil}, _), do: "  off  #{label(key)} #{reason}#{detail(key, nil)}"

  def describe({key, reason, check} = entry, report) do
    role =
      if Standards.advisory?(Catalog.id(entry), report.protected),
        do: "advisory",
        else: "required"

    "  on   #{label(key)} #{description(check)} · #{reason}#{detail(key, report)} · #{role}"
  end

  defp description({:credo, _, rules}), do: Credo.description(rules)
  defp description(%{description: text}), do: text

  defp detail(:coverage, %{} = report), do: " · #{coverage_summary(report)}"
  defp detail(:maintainability, _), do: " · #{Credo.label(:maintainability)}"
  defp detail(_, _), do: ""

  defp coverage_summary(%{previous_coverage: pct}), do: total(pct) <> " (stale)"
  defp coverage_summary(%{coverage: nil}), do: "no local measurement"
  defp coverage_summary(%{coverage: pct}), do: total(pct)
  defp total(pct), do: "last CI " <> :erlang.float_to_binary(pct * 1.0, decimals: 2) <> "%"

  defp label(key), do: key |> inspect() |> String.trim_leading(":") |> String.pad_trailing(17)

  @doc "Return the original agent fields and normalized, source-specific observations."
  @spec agent(t()) :: map()
  def agent(report) do
    report
    |> Map.take([:state, :measured, :coverage, :advisories, :failures, :next, :observations])
    |> Map.put(:steps, report.practices)
  end

  defp practices(statuses) do
    for {key, title} <- Standards.practices() do
      %{
        step: to_string(key),
        title: title,
        status: Keyword.fetch!(statuses, key),
        run: "mix plumbline --only #{key} --agent"
      }
    end
  end

  @doc "Show the next batch of repairs separately from the available protection."
  @spec preview(t(), pos_integer()) :: String.t()
  def preview(report, limit \\ 5) when is_integer(limit) and limit > 0 do
    Enum.join([levels(report), available(report), "", repairs(report.suggestions, limit)], "\n")
  end

  @doc "Show the same protection and measurement in both commands."
  @spec levels(t()) :: String.t()
  def levels(report) do
    "Protected  #{protection(report)}#{coverage(report.floor)}\nMeasured   #{measured(report)}"
  end

  @doc "Name the accepted standard and any independent API protection."
  @spec protection(t()) :: String.t()
  def protection(report),
    do: standard_name(report.protected, report.api.status in [:protected, :changed])

  defp standard_name(id, api), do: Standards.title(id) <> if(api, do: " + API", else: "")

  defp measured(%{state: :measured} = report),
    do: Standards.title(report.measured) <> coverage(report.coverage)

  defp measured(report), do: to_string(report.state)

  @doc "Show the same candidate that the proposal command can write."
  @spec available(t()) :: String.t()
  def available(report) do
    case Lock.candidate(report) do
      {:ok, lock} ->
        summary = standard_name(lock.through, lock[:api]) <> coverage(lock.floor)
        "Available  #{summary} · mix plumbline.climb --propose"

      {:error, _} ->
        "Available  none"
    end
  end

  defp coverage(nil), do: ""
  defp coverage(pct), do: " · #{pct}% coverage"

  defp repairs([], _), do: "No repairs needed."

  defp repairs(actions, limit) do
    batch = Enum.take(actions, limit)
    rows = Enum.with_index(batch, fn action, index -> "  #{index + 1}. #{action}" end)
    Enum.join(["Next repairs (#{length(batch)} of #{length(actions)})" | rows], "\n")
  end
end
