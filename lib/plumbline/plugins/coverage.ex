defmodule Plumbline.Plugins.Coverage do
  @moduledoc "Require minimum line coverage from the package test suite."
  @behaviour Plumbline.Plugin

  alias Plumbline.Plugin.{Context, Execution, Observation, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    {:ok, specification(check(opts), Keyword.get(opts, :threshold, 90))}
  end

  @doc "Restore capture and threshold settings for a public command tuple."
  @spec from_command(Plumbline.Plugin.command()) :: Spec.t()
  def from_command({[_, value], _} = command) do
    {number, ""} = Float.parse(value)
    specification(command, if(number == trunc(number), do: trunc(number), else: number))
  end

  defp specification(command, threshold) do
    %{
      Spec.command(command)
      | output: :capture,
        env: [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}],
        settings: %{threshold: threshold}
    }
  end

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(_, %{output: output}) do
    with [_, percent] <-
           Regex.scan(~r/^\|([^|\r\n]*)\|\s*Total\s*\|/m, strip(output)) |> List.last(),
         number when is_float(number) <- percentage(String.trim(percent)) do
      {:ok, %Observation{metrics: %{line_percent: number}}}
    else
      _ -> {:error, "No line coverage total from mix test --cover."}
    end
  end

  defp strip(output), do: String.replace(output, ~r/\e\[[0-9;]*m/, "")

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

  @doc "Show only the current assessment's total when it is available."
  @spec summary(map()) :: String.t()
  def summary(%{state: :measured, coverage: nil}), do: "no local measurement"
  def summary(%{state: :measured, coverage: pct}), do: "last CI #{format(pct)}"
  def summary(_), do: last_result()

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

  @doc "Parse and store a display value for callers of the original helper."
  @spec capture(String.t(), non_neg_integer()) :: {non_neg_integer(), float() | nil}
  def capture(output, status) do
    case decode(Spec.command(check()), %Execution{output: output, exit_code: status}) do
      {:ok, %{metrics: %{line_percent: number}}} ->
        display(number)
        {status, number}

      {:error, message} ->
        display(nil)
        Mix.shell().error(message)
        {max(1, status), nil}
    end
  end

  @doc "Update the optional display file independently of assessment."
  @spec display(number() | nil) :: :ok
  def display(nil) do
    File.rm(@result)
    :ok
  end

  def display(number) do
    File.mkdir_p!(Path.dirname(@result))
    File.write!(@result, format(number) <> "\n")
  end

  defp format(number), do: :erlang.float_to_binary(number * 1.0, decimals: 2) <> "%"

  defp percentage(value) do
    case Float.parse(value) do
      {number, "%"} when number >= 0 and number <= 100 -> number
      _ -> nil
    end
  end
end
