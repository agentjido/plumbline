# Adapted from Covenant 0.2.0. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Mutation.Reviews do
  @moduledoc """
  Match each human decision to one exact change. Moving a site, changing a
  replacement or adding a test that catches the change invalidates the decision.
  """

  alias Plumbline.Mutation.Mutant

  @sorts ~w(equivalent log-only dead-code timeout evaluation-gap decision-hole unpromised)
  @fields ~w(at operator mutation sort reason)
  @key ~w(at operator mutation)

  @doc "Read optional survivor decisions. Ignore absent files and reject incomplete rows."
  @spec load!(Path.t()) :: [map()]
  def load!(path) do
    legacy = Path.rootname(path) <> ".yml"

    if File.exists?(legacy) do
      Mix.raise("Convert #{legacy} to a JSON array in #{path}, then remove #{legacy}.")
    end

    case File.read(path) do
      {:ok, text} -> parse!(String.trim(text), path)
      {:error, :enoent} -> []
      {:error, reason} -> Mix.raise("Cannot read #{path} (#{inspect(reason)}).")
    end
  end

  defp parse!("", _), do: []

  defp parse!(text, path) do
    case JSON.decode(text) do
      {:ok, rows} when is_list(rows) -> validate!(rows, path)
      _ -> Mix.raise("Expected a JSON array of survivor decisions in #{path}.")
    end
  end

  defp validate!(rows, path) do
    operators = Enum.map(Mutant.operators(), &to_string/1)

    for {row, index} <- Enum.with_index(rows, 1) do
      unless is_map(row) and Enum.all?(@fields, &present?(row[&1])) and
               row["operator"] in operators and row["sort"] in @sorts,
             do:
               Mix.raise(
                 "Check decision #{index} in #{path}. Supply at, operator, mutation, sort and reason."
               )
    end

    if Enum.uniq_by(rows, &Map.take(&1, @key)) != rows,
      do: Mix.raise("Duplicate survivor decision in #{path}.")

    rows
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  @doc "Return all surviving changes and any missing, ambiguous or stale decisions."
  @spec reconcile([Mutant.t()], [map()], Path.t(), boolean()) :: {[map()], [String.t()]}
  def reconcile(mutants, reviews, path, limited?) do
    groups = Enum.group_by(mutants, &key/1)
    by_key = Map.new(reviews, &{Map.take(&1, @key), &1})

    survivors =
      for m <- mutants, m.verdict in [:survived, :timeout] do
        k = key(m)
        review = if length(groups[k]) == 1, do: by_key[k]

        Map.merge(k, %{
          "id" => m.id,
          "verdict" => to_string(m.verdict),
          "sort" => review["sort"],
          "reason" => review["reason"]
        })
      end

    stale =
      for {k, _} <- Enum.sort(by_key),
          stale?(groups[k], limited?),
          do: "#{path} review #{k["at"]} #{k["operator"]} #{k["mutation"]} is stale or ambiguous."

    unsorted = for %{"sort" => nil} = row <- survivors, do: pending(row)
    {survivors, unsorted ++ stale}
  end

  defp key(m),
    do: %{
      "at" => Mutant.at(m),
      "operator" => to_string(m.operator),
      "mutation" => Mutant.mutation(m)
    }

  defp stale?(nil, limited?), do: not limited?
  defp stale?([m], _), do: m.verdict not in [:survived, :timeout]
  defp stale?(_, _), do: true

  defp pending(row) do
    outcome = if row["verdict"] == "timeout", do: "timed out (a survivor)", else: "survived"

    "#{row["at"]}: mutant #{row["id"]} (#{row["operator"]} #{row["mutation"]}) #{outcome}. " <>
      "Check the written rule before adding a test. Leave survivor decisions to maintainers."
  end
end
