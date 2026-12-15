defmodule Plumbline.Plugins.Coverage do
  @moduledoc "Require minimum line coverage from the package test suite."
  @behaviour Plumbline.Plugin

  @result "cover/plumbline.txt"

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: check([])

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    threshold = Keyword.validate!(opts, threshold: 90)[:threshold]

    unless is_number(threshold) and threshold >= 0 and threshold <= 100 do
      Mix.raise("Expected a coverage threshold between 0 and 100.")
    end

    {["plumbline.coverage", to_string(threshold)], "test line coverage >= #{threshold}%"}
  end

  @doc "Read the numeric total recorded by the coverage command."
  @spec measurement() :: number() | nil
  def measurement do
    with {:ok, value} <- File.read(@result),
         {number, "%"} <- Float.parse(String.trim(value)) do
      number
    else
      _ -> nil
    end
  end

  @doc "Show the most recent local CI measurement without running tests."
  @spec last_result() :: String.t()
  def last_result do
    case File.read(@result) do
      {:ok, value} -> "last CI #{String.trim(value)}"
      _ -> "no local measurement"
    end
  end

  @doc "Record the total from Mix's summary for display only. Mix enforces the threshold."
  @spec record(String.t(), non_neg_integer()) :: non_neg_integer()
  def record(output, status) do
    plain = String.replace(output, ~r/\e\[[0-9;]*m/, "")

    case Regex.scan(~r/^\|\s*([\d.]+%)\s*\|\s*Total\s*\|/m, plain) |> List.last() do
      [_, percent] ->
        File.mkdir_p!(Path.dirname(@result))
        File.write!(@result, percent <> "\n")
        status

      nil ->
        File.rm(@result)
        Mix.shell().error("No line coverage total from mix test --cover.")
        1
    end
  end
end
