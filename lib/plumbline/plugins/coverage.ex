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
    case File.read(@result) do
      {:ok, value} -> percentage(String.trim(value))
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
    {code, _} = capture(output, status)
    code
  end

  @doc "Return this run's exit code and numeric total. The file is only for display."
  @spec capture(String.t(), non_neg_integer()) :: {non_neg_integer(), float() | nil}
  def capture(output, status) do
    plain = String.replace(output, ~r/\e\[[0-9;]*m/, "")

    with [_, percent] <- Regex.scan(~r/^\|\s*([^|\s]+)\s*\|\s*Total\s*\|/m, plain) |> List.last(),
         number when is_float(number) <- percentage(percent) do
      File.mkdir_p!(Path.dirname(@result))
      File.write!(@result, percent <> "\n")
      {status, number}
    else
      _ ->
        File.rm(@result)
        Mix.shell().error("No line coverage total from mix test --cover.")
        {if(status == 0, do: 1, else: status), nil}
    end
  end

  defp percentage(value) do
    case Float.parse(value) do
      {number, "%"} when number >= 0 and number <= 100 -> number
      _ -> nil
    end
  end
end
