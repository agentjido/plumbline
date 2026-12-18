defmodule Plumbline.Mutation.Controls do
  @moduledoc "Compare surviving changes with other tests. Controls never earn proof credit."

  alias Plumbline.Mutation.Collector

  @doc "Require distinct test identities and at least one test from each requested file."
  @spec inventory!([module()], [Path.t()], map()) :: map()
  def inventory!(modules, files, proofs) do
    entries =
      for mod <- modules, test <- mod.__ex_unit__().tests do
        {key, data, _} = Collector.entry(test)

        if Map.has_key?(proofs, data["module"] <> "." <> data["name"]),
          do: Mix.raise("Control #{key} is already a selected proof.")

        {key, data}
      end

    tests = Map.new(entries)
    found = tests |> Map.values() |> Enum.map(& &1["file"]) |> Enum.uniq() |> Enum.sort()

    if map_size(tests) != length(entries) or found != files,
      do: Mix.raise("Each control file must supply distinct tests. Discard the run.")

    tests
  end

  @doc "Only a failed test detects a change. Abort if a surviving change no longer compiles."
  @spec verdict!(String.t(), {:ok, map()} | {:error, String.t()}) :: map()
  def verdict!(id, {:error, reason}),
    do: Mix.raise("Could not compile #{id} for controls. Discard the run. #{reason}")

  def verdict!(_, {:ok, outcomes}) do
    failed = for {key, :failed} <- outcomes, do: key
    unknown = for {key, state} <- outcomes, state in [:invalid, :timeout], do: key
    %{"failed" => Enum.sort(failed), "inconclusive" => Enum.sort(unknown)}
  end
end
