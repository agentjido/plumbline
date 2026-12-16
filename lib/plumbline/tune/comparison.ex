defmodule Plumbline.Tune.Comparison do
  @moduledoc "Compare explicit reports in memory. A changed test can itself be the subject of a challenge."

  @identity ~w(id dimension metric unit direction target required preserve policy)
  @common ~w(project policy toolchain)
  @excluded ~w(excluded skip)

  @doc "Attach current minus baseline and identity changes where the measurements agree on scope."
  @spec compare(map(), map() | nil) :: map()
  def compare(report, nil) do
    Map.put(report, "comparison", %{"baseline" => nil, "status" => "none"})
  end

  def compare(
        report,
        %{
          "schema_version" => 2,
          "snapshot" => snapshot,
          "inputs" => inputs,
          "objectives" => [_ | _] = rows
        } = baseline
      )
      when is_binary(snapshot) and is_map(inputs) do
    unless Enum.all?(rows, &match?(%{"id" => id} when is_binary(id), &1)), do: invalid!()
    previous = Map.new(rows, &{&1["id"], &1})
    if map_size(previous) != length(rows), do: Mix.raise("Duplicate baseline objectives.")
    verifiers = inputs["verifiers"] != report["inputs"]["verifiers"]

    objectives =
      for row <- report["objectives"] do
        changes = changed(row["id"], report["inputs"], inputs)

        row
        |> compare_row(previous[row["id"]], changes, snapshot == report["snapshot"])
        |> preserve()
      end

    removed = removed(report, baseline)

    comparable = removed == [] and Enum.all?(objectives, &(&1["incomparable"] == []))

    comparison = %{
      "baseline" => snapshot,
      "removed" => removed,
      "verifiers_changed" => verifiers,
      "status" => if(comparable, do: "comparable", else: "incomparable")
    }

    Map.merge(report, %{"objectives" => objectives, "comparison" => comparison})
  end

  def compare(_, _), do: Mix.raise("Expected a version 2 Plumbline baseline report.")

  defp removed(report, baseline) do
    if Map.take(report, ~w(scope through)) == Map.take(baseline, ~w(scope through)),
      do: ids(baseline["objectives"]) -- ids(report["objectives"]),
      else: []
  end

  defp changed(id, current, previous) do
    keys = @common ++ fixed(id)

    if current["tracked"] == true and previous["tracked"] == true do
      for key <- keys, current[key] != previous[key], do: key
    else
      ["unknown_inputs"]
    end
  end

  defp fixed("defect_detection"), do: ~w(implementation specification fixtures challenge)
  defp fixed("obligations"), do: ~w(specification)

  defp fixed(id) when id in ~w(tests coverage obligation_tests api covenant examples performance),
    do: ~w(specification fixtures verifiers)

  defp fixed(_), do: []

  defp compare_row(row, nil, _, _), do: Map.put(row, "incomparable", ["missing_step"])

  defp compare_row(row, previous, changes, same_snapshot) do
    old = previous["evidence"]
    new = row["evidence"]
    validate!(previous, old)
    reasons = changes ++ differences(row, previous)

    conflict =
      same_snapshot and changes == [] and row["policy"] == previous["policy"] and
        outcome(row) != outcome(previous)

    row
    |> Map.put("cases", case_changes(row, previous))
    |> Map.put("findings", changes(new["findings"], old["findings"]))
    |> delta(previous["current"], reasons, conflict)
  end

  defp outcome(%{"id" => "tests", "counts" => counts, "inventory" => ids} = row),
    do: {counts, ids, excluded(row), row["evidence"]["findings"]}

  defp outcome(row), do: row["evidence"]

  defp case_changes(%{"id" => "tests"} = row, previous) do
    old = previous["evidence"]["cases"]

    cond do
      row["inventory"] == previous["inventory"] ->
        %{"added" => [], "removed" => []}

      Enum.any?(old, &(&1["status"] == "pass")) or previous["counts"]["pass"] == nil ->
        changes(row["evidence"]["cases"], old)

      true ->
        nil
    end
  end

  defp case_changes(%{"preserve" => "passing_cases"} = row, previous) do
    before = previous["evidence"]["cases"]
    current = row["evidence"]["cases"]
    old = Map.new(before, &{&1["id"], &1["status"]})

    transitions =
      for item <- current, id = item["id"], from = old[id], from != item["status"] do
        %{"id" => id, "from" => from, "to" => item["status"]}
      end

    Map.put(changes(current, before), "transitions", transitions)
  end

  defp case_changes(row, previous),
    do: changes(row["evidence"]["cases"], previous["evidence"]["cases"])

  defp validate!(row, %{"cases" => cases, "findings" => findings, "metrics" => metrics})
       when is_list(cases) and is_list(findings) and is_map(metrics) do
    valid =
      is_number(row["current"]) or
        (is_nil(row["current"]) and row["evidence"]["status"] != "complete")

    unless valid and metrics[row["metric"]] == row["current"] and
             Enum.all?(cases ++ findings, &is_map/1),
           do: invalid!()
  end

  defp validate!(_, _), do: invalid!()
  @spec invalid!() :: no_return()
  defp invalid!, do: Mix.raise("Invalid baseline evidence.")

  defp differences(row, previous) do
    checks = [
      {"objective", Map.take(row, @identity) != Map.take(previous, @identity)},
      {"inventory", row["inventory"] != previous["inventory"]},
      {"exclusions", excluded(row) != excluded(previous)},
      {"incomplete",
       row["evidence"]["status"] != "complete" or previous["evidence"]["status"] != "complete"}
    ]

    for {name, true} <- checks, do: name
  end

  defp excluded(row) do
    for item <- row["evidence"]["cases"], item["status"] in @excluded, do: item["id"]
  end

  defp changes(new, old) do
    after_ids = ids(new)
    before_ids = ids(old)
    %{"added" => after_ids -- before_ids, "removed" => before_ids -- after_ids}
  end

  defp ids(entries), do: for(entry <- entries, id = entry["id"], do: id)

  defp delta(row, _, _, true) do
    row |> Map.put("status", "unverified") |> Map.put("incomparable", ["conflicting_evidence"])
  end

  defp delta(%{"current" => value} = row, base, [], false)
       when is_number(value) and is_number(base) do
    Map.merge(row, %{"baseline" => base, "delta" => value - base, "incomparable" => []})
  end

  defp delta(row, _, reasons, false), do: Map.put(row, "incomparable", reasons)

  defp preserve(%{"preserve" => nil} = row), do: row

  defp preserve(%{"incomparable" => []} = row) do
    ids = regressions(row)
    status = if ids == [], do: "pass", else: "fail"
    Map.put(row, "preservation", %{"status" => status, "regressions" => ids})
  end

  defp preserve(row),
    do: Map.put(row, "preservation", %{"status" => "unverified", "regressions" => nil})

  defp regressions(%{"preserve" => "no_new_findings"} = row), do: row["findings"]["added"]

  defp regressions(%{"preserve" => "passing_cases"} = row) do
    for %{"id" => id, "from" => "pass"} <- row["cases"]["transitions"], do: id
  end
end
