defmodule Plumbline.Report do
  @moduledoc "Present an assessment with independent API and behavior protection."

  alias Plumbline.API
  alias Plumbline.Catalog
  alias Plumbline.Contract.Observation
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Repairs
  alias Plumbline.Standards

  @type t :: %{
          optional(:previous_coverage) => number(),
          api: API.contracts(),
          behavior: API.contracts(),
          observations: %{String.t() => Observation.result()},
          plan: Plan.t(),
          lock: Lock.t() | nil,
          policy_changes: [String.t()],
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
  def progress(%{provider: provider, spec: spec}) do
    if function_exported?(provider, :progress, 1), do: provider.progress(spec), else: ""
  end

  @doc "Format the verdict and select guidance without changing the assessment."
  @spec complete(map(), [Observation.result()]) :: t()
  def complete(assessment, history) do
    {standards, summaries} = Enum.map_reduce(assessment.standards, %{}, &standard/2)

    {id, metric} = Standards.floor_metric()

    report =
      Map.merge(assessment, %{
        standards: standards,
        summaries: summaries,
        coverage: get_in(assessment.observations, [id, :metrics, metric]),
        practices: practices(assessment.practices)
      })

    actions = Repairs.suggestions(report)

    report =
      Map.merge(report, %{next: List.first(actions, "No repairs needed."), suggestions: actions})

    case Enum.find(history, &(&1.id == id)) do
      %{metrics: %{^metric => pct}} -> Map.put(report, :previous_coverage, pct)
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

  defp summary({key, actions}) do
    provider = Catalog.provider(key)

    if function_exported?(provider, :summary, 1),
      do: provider.summary(actions),
      else: Enum.join(actions, " ")
  end

  @doc "Present the command and its selection reason."
  @spec describe(Plan.entry(), t()) :: String.t()
  def describe({key, reason, nil}, _), do: "  off  #{label(key)} #{reason}#{detail(key, nil)}"

  def describe({key, reason, check}, report) do
    role =
      if Standards.advisory?(Standards.task(key), report.protected),
        do: "advisory",
        else: "required"

    "  on   #{label(key)} #{check.description} · #{reason}#{detail(key, report)} · #{role}"
  end

  defp detail(key, report) do
    provider = Catalog.provider(key)

    if Code.ensure_loaded?(provider) and function_exported?(provider, :detail, 1),
      do: provider.detail(report),
      else: ""
  end

  defp label(key), do: key |> inspect() |> String.trim_leading(":") |> String.pad_trailing(17)

  @doc "Return the original agent fields and normalized, source-specific observations."
  @spec agent(t()) :: map()
  def agent(report) do
    keys = [:state, :measured, :coverage, :advisories, :failures, :next, :observations]
    keys = if report.behavior.status == :none, do: keys, else: [:behavior | keys]
    keys = if report.policy_changes == [], do: keys, else: [:policy_changes | keys]
    report |> Map.take(keys) |> Map.put(:steps, report.practices)
  end

  @doc "Show passing named scenarios separately from unnamed proofs."
  @spec scenarios(map() | nil) :: [String.t()]
  def scenarios(%{cases: [_ | _] = rows}) do
    groups = rows |> Enum.group_by(& &1["obligation"]) |> Enum.sort()

    details =
      for {id, group} <- groups do
        "  #{ratio(group)}  #{id} · #{hd(group)["feature"]}"
      end

    gaps =
      for row <- rows, row["status"] != "pass" do
        location = if row["file"], do: " at #{row["file"]}:#{row["line"]}", else: ""
        "    #{row["status"]}  #{row["id"]}#{location}"
      end

    ["Scenarios  #{ratio(rows)} passed" | details ++ gaps]
  end

  def scenarios(_), do: []

  defp ratio(rows), do: "#{Enum.count(rows, &(&1["status"] == "pass"))}/#{length(rows)}"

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
    Enum.join(
      [
        levels(report),
        decision(report),
        available(report),
        "",
        repairs(report.suggestions, limit)
      ],
      "\n"
    ) <>
      Catalog.climb_notes(report.plan, fn -> Plumbline.Evidence.fingerprint(report.plan) end)
  end

  @doc "Describe the recorded CI decision independently of the measured standard."
  @spec verdict(t()) :: String.t()
  def verdict(%{failures: [_ | _]}), do: "FAIL"
  def verdict(%{state: :measured}), do: "PASS"
  def verdict(_), do: "unverified"

  defp decision(report) do
    suffix = if report.failures == [], do: "", else: " · " <> Enum.join(report.failures, ", ")
    "CI         " <> verdict(report) <> suffix
  end

  @doc "Show the same protection and measurement in both commands."
  @spec levels(t()) :: String.t()
  def levels(report) do
    lines = [
      "Protected  #{protection(report)}#{coverage(report.floor)}",
      "Measured   #{measured(report)}"
    ]

    Enum.join(lines ++ report.policy_changes, "\n")
  end

  @doc "Name the accepted standard and any independent contract protection."
  @spec protection(t()) :: String.t()
  def protection(report) do
    api = report.api.status in [:protected, :changed]
    behavior = report.behavior.status in [:protected, :changed]
    standard_name(report.protected, api, behavior)
  end

  defp standard_name(id, api, behavior) do
    Standards.title(id) <>
      if(api, do: " + API", else: "") <> if(behavior, do: " + Behavior", else: "")
  end

  defp measured(%{state: :measured} = report),
    do: Standards.title(report.measured) <> coverage(report.coverage)

  defp measured(report), do: to_string(report.state)

  @doc "Show the same candidate that the proposal command can write."
  @spec available(t()) :: String.t()
  def available(report) do
    case Lock.candidate(report) do
      {:ok, lock} ->
        summary = standard_name(lock.through, lock[:api], lock[:behavior]) <> coverage(lock.floor)
        "Available  #{summary} · mix plumbline.lock"

      {status, _} when status in [:unchanged, :error] ->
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
