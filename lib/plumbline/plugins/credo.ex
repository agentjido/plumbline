defmodule Plumbline.Plugins.Credo do
  @moduledoc "Run strict Credo with the host configuration."
  @behaviour Plumbline.Plugin

  alias Plumbline.Contract.{Context, Execution, Observation, Spec}
  alias Plumbline.Digest

  @config ~w(.credo.exs config/.credo.exs)

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    command = check(opts)
    settings = %{strict: Keyword.get(opts, :strict, true), config: Digest.files(@config)}
    {:ok, %{Spec.command(command) | settings: settings, output: :json}}
  end

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts \\ []) do
    case Keyword.validate!(opts, strict: true)[:strict] do
      true -> {~w(credo --strict), "strict"}
      false -> {~w(credo), "project defaults"}
      _ -> Mix.raise("Expected a boolean for credo strict.")
    end
  end

  @impl true
  @spec detail(map() | nil) :: String.t()
  def detail(nil), do: ""

  def detail(_) do
    case Enum.filter(@config, &File.regular?/1) do
      [] -> ""
      files -> " · " <> Enum.join(files, ", ")
    end
  end

  @impl true
  @spec gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil
  def gap({_, %{settings: %{strict: true}}}, _, _), do: nil
  def gap(_, _, _), do: "Enable strict Credo."

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()}
  def decode(_, %{exit_code: 0}), do: {:ok, %Observation{}}

  def decode(_, %{output: output}) do
    # Preserve the original nonzero exit even when Credo could not print a report.
    with {:ok, %{"issues" => issues}} when is_list(issues) <- JSON.decode(output),
         %Observation{status: :complete} = report <- measure_issues(issues, :repairs) do
      {:ok, %{report | findings: repairs(report.findings)}}
    else
      _ -> {:ok, %Observation{}}
    end
  end

  @impl true
  @spec summary([String.t()]) :: String.t()
  def summary([action]), do: action
  def summary(actions), do: "#{length(actions)} files need attention. Run mix plumbline.climb."

  defp repairs(findings) do
    findings
    |> Enum.group_by(& &1.file)
    |> Enum.map(fn {file, rows} ->
      first = Enum.min_by(rows, &{-&1.priority, &1[:line], &1.rule})
      {first, file, length(rows)}
    end)
    |> Enum.sort_by(fn {row, file, count} -> {-row.priority, -count, file} end)
    |> Enum.map(fn {row, file, count} ->
      path = if row[:line], do: "#{file}:#{row.line}", else: file
      rule = List.last(String.split(row.rule, "."))
      label = if count == 1, do: "1 finding", else: "#{count} findings"
      repair = "#{path} · #{rule} · #{label} · #{row.message}"

      Map.put(
        Map.delete(row, :priority),
        :repair,
        String.replace(repair, ~r/[\x00-\x1f\x7f]+/, " ")
      )
    end)
  end

  @doc "Measure a resolved host or Plumbline Credo command without changing its CI settings."
  @spec measure(Spec.t(), function()) :: Observation.t()
  def measure(%Spec{args: ["credo" | _], env: env} = spec, command) do
    args = Spec.execution_args(%{spec | output: :json}) ++ ["--mute-exit-status"]
    env = Enum.uniq_by(env ++ [{"MIX_ENV", to_string(Mix.env())}], &elem(&1, 0))

    # Credo can report skipped files before the JSON. Do not accept a partial run.
    with {output, 0} <- command.("mix", args, env: env, stderr_to_stdout: true),
         {:ok, %{"issues" => issues}} when is_list(issues) <- JSON.decode(output) do
      measure_issues(issues)
    else
      _ -> unavailable()
    end
  rescue
    _ in [ErlangError, ArgumentError] -> unavailable()
  end

  defp unavailable do
    %Observation{status: :error, findings: ["Credo did not return a complete JSON report."]}
  end

  defp measure_issues(issues, mode \\ :tune) do
    rows =
      Enum.map(issues, fn issue ->
        case {finding(issue), mode} do
          {:invalid, _} -> :invalid
          {row, :repairs} -> Map.put(row, :priority, priority(issue))
          {row, :tune} -> row
        end
      end)

    if :invalid in rows do
      unavailable()
    else
      {findings, _} =
        rows
        |> Enum.sort_by(&{&1.file, &1[:line], &1.rule, &1})
        |> Enum.map_reduce(%{}, &identify/2)

      %Observation{metrics: %{findings: length(findings)}, findings: findings}
    end
  end

  defp priority(%{"priority" => value}) when is_number(value), do: value
  defp priority(_), do: 0

  defp finding(
         %{"check" => rule, "message" => message, "filename" => file, "line_no" => line} = issue
       )
       when is_binary(file) and file != "" do
    path = file |> Path.expand() |> Path.relative_to_cwd()
    symbol = if issue["scope"] in [nil, ""], do: path, else: issue["scope"]

    if Path.type(path) == :relative and valid_line?(line) and
         Enum.all?([symbol, rule, message], &text?/1) do
      trigger = issue["trigger"]
      expression = if is_binary(trigger), do: String.split(trigger), else: message
      row = %{file: path, rule: rule, message: message, symbol: symbol, expression: expression}
      if line, do: Map.put(row, :line, line), else: row
    else
      :invalid
    end
  end

  defp finding(_), do: :invalid
  defp valid_line?(line), do: is_nil(line) or (is_integer(line) and line > 0)
  defp text?(value), do: is_binary(value) and String.trim(value) != ""

  # Use the location for navigation only. Repeated identical triggers keep separate IDs.
  defp identify(row, counts) do
    {expression, finding} = Map.pop!(row, :expression)
    key = {row.file, row.rule, row.symbol, expression}
    count = Map.get(counts, key, 0) + 1
    id = :crypto.hash(:sha256, :erlang.term_to_binary({key, count})) |> Base.encode16()
    {Map.put(finding, :id, id), Map.put(counts, key, count)}
  end
end
