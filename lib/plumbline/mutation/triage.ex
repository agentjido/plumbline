defmodule Plumbline.Mutation.Triage do
  @moduledoc """
  Order unresolved survivors by observed calls and results from separate tests.
  Neither signal establishes that a requirement applies to a change.
  """

  @stop "Stop when you cannot show a supported input that breaks a stated outcome. " <>
          "Report open questions to the maintainer. Do not add requirements or approve survivors."

  @doc "Check that observations belong to this proof run and its selected comparison tests."
  @spec valid?(map(), map()) :: boolean()
  def valid?(report, group) do
    reach = Map.get(report, "reach", %{})
    targets = MapSet.new(report["mutants"], &function/1)

    is_map(reach) and
      Enum.all?(reach, fn {key, state} ->
        state in ~w(called uncalled) and MapSet.member?(targets, key)
      end) and
      controls?(report["controls"], group["controls"] || [], report)
  end

  defp controls?(nil, [], _), do: true

  defp controls?(%{"files" => files, "tests" => tests, "results" => results}, files, report)
       when files != [] and is_map(tests) and is_map(results) do
    ids = for %{"id" => id, "verdict" => "survived"} <- report["mutants"], do: id

    Enum.all?(tests, &separate?(&1, report["tests"])) and
      files == Enum.sort(Enum.uniq(for {_, test} <- tests, do: test["file"])) and
      Enum.sort(ids) == Enum.sort(Map.keys(results)) and
      Enum.all?(results, fn {_, result} -> complete?(result, tests) end)
  end

  defp controls?(_, _, _), do: false

  defp separate?({key, %{"module" => mod, "name" => name, "line" => line}}, proofs)
       when is_binary(mod) and is_binary(name) and is_integer(line),
       do: key == mod <> ":" <> name and not Map.has_key?(proofs, key)

  defp separate?(_, _), do: false

  defp complete?(%{"failed" => failed, "inconclusive" => unknown}, tests)
       when is_list(failed) and is_list(unknown) do
    keys = failed ++ unknown
    keys == Enum.uniq(keys) and Enum.all?(keys, &Map.has_key?(tests, &1))
  end

  defp complete?(_, _), do: false

  @doc "Group the finite review list. Keep every open change visible, including those outside the observed path."
  @spec review(map()) :: {map() | nil, map()}
  def review(report) do
    mutants = Map.new(report["mutants"], &{&1["id"], &1})
    controls = report["controls"]

    rows =
      for %{"sort" => nil, "verdict" => "survived", "id" => id} = row <- report["survivors"] do
        name = function(mutants[id])
        reach = get_in(report, ["reach", name]) || "unknown"
        control = outcome(get_in(controls, ["results", id]))
        Map.merge(row, %{"function" => name, "reach" => reach, "control" => control})
      end

    queue =
      rows
      |> Enum.group_by(&{&1["reach"], &1["control"]})
      |> Enum.sort_by(fn {key, _} -> priority(key) end)
      |> Enum.map(fn {{reach, control}, changes} ->
        %{
          reach: reach,
          control: control,
          by_function: Enum.group_by(changes, & &1["function"], & &1["id"])
        }
      end)

    first = Enum.min_by(rows, &priority({&1["reach"], &1["control"]}), fn -> nil end)

    {first,
     %{
       action: action(rows, report["problems"]),
       controls: controls["files"] || [],
       reach: Enum.frequencies_by(rows, & &1["reach"]),
       coverage: Enum.frequencies_by(rows, & &1["control"]),
       groups: queue,
       stop_when: @stop
     }}
  end

  defp action(_, []), do: :complete

  defp action(rows, problems) do
    cond do
      length(problems) > length(rows) ->
        :inspect_challenge

      Enum.any?(rows, &(&1["control"] == "inconclusive")) ->
        :inspect_challenge

      Enum.all?(rows, &(&1["reach"] == "uncalled" or &1["control"] == "detected")) ->
        :stop_for_review

      true ->
        :review
    end
  end

  defp function(%{"module" => mod, "function" => name}) when is_binary(mod) and is_binary(name),
    do: mod <> "." <> name

  defp function(_), do: "unknown"

  defp outcome(nil), do: "unmeasured"
  defp outcome(%{"failed" => [_ | _]}), do: "detected"
  defp outcome(%{"inconclusive" => [_ | _]}), do: "inconclusive"
  defp outcome(_), do: "missed"

  # Unknown data must not hide a possible gap. A function call does not imply a line hit.
  defp priority({reach, control}) do
    {reach == "uncalled", control == "detected", control == "inconclusive", reach == "unknown"}
  end
end
