# Adapted from Covenant 0.2.0. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Mutation.Matrix do
  @moduledoc """
  Credit a change to every test that detected it and to each distinct
  obligation those tests prove. Timeouts survive. Invalid changes have no score.
  """

  alias Plumbline.Mutation.{Mutant, Reviews}

  @doc "Record a complete test run against one compiled change."
  @spec verdict(Mutant.t(), %{String.t() => atom()}) :: Mutant.t()
  def verdict(mutant, outcomes) do
    failed = for {key, state} <- outcomes, state in [:failed, :invalid], do: key
    timeouts = for {key, :timeout} <- outcomes, do: key

    result =
      cond do
        failed != [] -> :killed
        timeouts != [] -> :timeout
        true -> :survived
      end

    %{
      mutant
      | verdict: result,
        killed_by: Enum.sort(failed),
        timeouts: Enum.sort(timeouts),
        replacement: nil
    }
  end

  @doc "Build the complete JSON report after the worker verifies the restored original."
  @spec build(map(), [Mutant.t()], map(), [Path.t()], non_neg_integer()) :: map()
  def build(subject, mutants, tests, files, baseline_ms) do
    credited = Enum.map(mutants, &credit(&1, tests))
    path = subject["reviews"]

    {survivors, problems} =
      Reviews.reconcile(credited, Reviews.load!(path), path, subject["limited"])

    %{
      "component" => subject["component"],
      "modules" => subject["modules"],
      "files" => files,
      "seed" => subject["seed"],
      "timeout_ms" => subject["timeout_ms"],
      "jobs" => 1,
      "fail_fast" => false,
      "macros" => subject["macros"],
      "callers" => subject["callers"],
      "baseline" => %{"tests" => map_size(tests), "ms" => baseline_ms},
      "verified_original" => true,
      "summary" => summary(credited, survivors),
      "mutants" => Enum.map(credited, &Mutant.to_map/1),
      "obligations" => Map.new(subject["ids"], &{&1, obligation_stats(&1, credited)}),
      "tests" => Map.new(tests, fn {key, test} -> {key, test_stats(key, test, credited)} end),
      "survivors" => survivors,
      "problems" => check_valid(credited, problems)
    }
    |> selection(subject)
  end

  defp check_valid(credited, problems) do
    if Enum.all?(credited, &(&1.verdict == :invalid)),
      do: ["No change compiled. Select at least one valid change." | problems],
      else: problems
  end

  defp selection(report, %{"limited" => true} = subject),
    do: Map.put(report, "selection", Map.take(subject, ~w(only modules)))

  defp selection(report, _), do: report

  defp credit(mutant, tests) do
    ids = for key <- mutant.killed_by, id <- Map.fetch!(tests, key)["obligations"], do: id
    %{mutant | obligations: Enum.sort(Enum.uniq(ids))}
  end

  defp obligation_stats(id, mutants) do
    {all, unique} = kills(mutants, :obligations, id)

    %{
      "killed" => length(all),
      "unique" => length(unique),
      "mutants" => all,
      "unique_mutants" => unique
    }
  end

  defp test_stats(key, test, mutants) do
    {all, unique} = kills(mutants, :killed_by, key)

    Map.merge(test, %{
      "kills" => length(all),
      "unique_kills" => length(unique),
      "mutants" => all,
      "unique_mutants" => unique,
      "mutation_blind" => test["mutation_blind"] || unique == []
    })
  end

  defp kills(mutants, field, key) do
    all = for m <- mutants, key in Map.fetch!(m, field), do: m.id
    unique = for m <- mutants, Map.fetch!(m, field) == [key], do: m.id
    {all, unique}
  end

  defp summary(mutants, survivors) do
    counts = Enum.frequencies_by(mutants, & &1.verdict)
    killed = Map.get(counts, :killed, 0)
    total = killed + length(survivors)
    unsorted = Enum.count(survivors, &is_nil(&1["sort"]))

    %{
      "mutants" => length(mutants),
      "killed" => killed,
      "survived" => Map.get(counts, :survived, 0),
      "timeouts" => Map.get(counts, :timeout, 0),
      "invalid" => Map.get(counts, :invalid, 0),
      "partial" => 0,
      "score" => if(total > 0, do: Float.round(killed / total, 4)),
      "annotated" => length(survivors) - unsorted,
      "unsorted" => unsorted
    }
  end
end
