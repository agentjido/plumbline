defmodule Plumbline.Tune.Comparison do
  @moduledoc "Compare explicit reports in memory. A changed test can itself be the subject of a challenge."

  @identity ~w(id order dimension metric unit direction target required)
  @inputs ~w(project policy toolchain fixtures challenge)
  @excluded ~w(excluded skip)

  @doc "Attach current minus baseline and identity changes where the measurements agree on scope."
  @spec compare(map(), map() | nil) :: map()
  def compare(report, nil) do
    Map.put(report, "comparison", %{"baseline" => nil, "status" => "none"})
  end

  def compare(
        report,
        %{
          "schema_version" => 1,
          "snapshot" => snapshot,
          "inputs" => inputs,
          "objectives" => [_ | _] = rows
        } = baseline
      )
      when is_binary(snapshot) and is_map(inputs) do
    unless Enum.all?(rows, &match?(%{"id" => id} when is_binary(id), &1)), do: invalid!()
    previous = Map.new(rows, &{&1["id"], &1})
    if map_size(previous) != length(rows), do: Mix.raise("Duplicate baseline objectives.")
    changed = for key <- @inputs, report["inputs"][key] != inputs[key], do: key

    changes =
      if baseline["standard"] == report["standard"], do: changed, else: ["standard" | changed]

    verifiers = inputs["verifiers"] != report["inputs"]["verifiers"]

    objectives =
      for row <- report["objectives"] do
        compare_row(row, previous[row["id"]], changes, verifiers, snapshot == report["snapshot"])
      end

    comparable = Enum.all?(objectives, &(&1["incomparable"] == []))

    comparison = %{
      "baseline" => snapshot,
      "verifiers_changed" => verifiers,
      "status" => if(comparable, do: "comparable", else: "incomparable")
    }

    %{report | "objectives" => objectives}
    |> Map.put("comparison", comparison)
    |> check_conflicts()
  end

  def compare(_, _), do: Mix.raise("Expected a version 1 Plumbline baseline report.")

  defp compare_row(row, nil, _, _, _), do: Map.put(row, "incomparable", ["missing_step"])

  defp compare_row(row, previous, changes, verifiers, same_snapshot) do
    old = previous["evidence"]
    new = row["evidence"]
    validate!(previous, old)
    reasons = changes ++ differences(row, previous, verifiers)

    conflict =
      same_snapshot and changes == [] and not verifiers and outcome(row) != outcome(previous)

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

  defp differences(row, previous, verifiers) do
    checks = [
      {"objective", Map.take(row, @identity) != Map.take(previous, @identity)},
      {"verifiers", verifiers and row["id"] in ~w(tests obligation_tests)},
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

  defp check_conflicts(%{"scope" => "all"} = report) do
    %{report | "complete" => Enum.all?(report["objectives"], &(&1["status"] == "pass"))}
  end

  defp check_conflicts(report), do: report
end
