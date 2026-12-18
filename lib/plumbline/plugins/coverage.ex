defmodule Plumbline.Plugins.Coverage do
  @moduledoc "Require minimum line coverage from the package test suite."
  @behaviour Plumbline.Plugin

  alias Mix.Tasks.Test.Coverage, as: NativeCoverage
  alias Plumbline.Contract.{Context, Execution, Observation, Spec}

  @marker "PLUMBLINE_COVERAGE "
  @test_env [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}]

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    {:ok,
     %{
       Spec.command(check(opts))
       | output: :capture,
         env: @test_env,
         settings: %{threshold: Keyword.get(opts, :threshold, 90), seed: 0}
     }}
  end

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(_, %{output: output}) do
    case failures(output) do
      0 ->
        total_from(output)

      count ->
        {:ok,
         %Observation{
           metrics: %{test_failures: count},
           findings: [test_error(count)],
           status: :error
         }}
    end
  end

  defp failures(output) do
    case Regex.run(~r/^PLUMBLINE_TEST_FAILURES ([1-9]\d*)\r?$/m, output) do
      [_, count] -> String.to_integer(count)
      nil -> 0
    end
  end

  defp test_error(count) do
    label = if count == 1, do: "1 test failed", else: "#{count} tests failed"
    "#{label} during coverage. Run mix test --seed 0 before measuring again."
  end

  defp total_from(output) do
    with [_, percent] <-
           Regex.scan(~r/^\|([^|\r\n]*)\|\s*Total\s*\|/m, strip(output)) |> List.last(),
         {number, "%"} when number >= 0 and number <= 100 <- Float.parse(String.trim(percent)) do
      {:ok, %Observation{metrics: %{line_percent: number}}}
    else
      _ -> {:error, "No line coverage total from mix test --cover."}
    end
  end

  defp strip(output), do: String.replace(output, ~r/\e\[[0-9;]*m/, "")

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts \\ []) do
    threshold = Keyword.validate!(opts, threshold: 90)[:threshold]

    unless is_number(threshold) and threshold >= 0 and threshold <= 100 do
      Mix.raise("Expected a coverage threshold between 0 and 100.")
    end

    {["plumbline.coverage", to_string(threshold)], "test line coverage >= #{threshold}%"}
  end

  @doc "Run a focused test suite in the test environment without replacing full CI evidence."
  @impl true
  @spec focused(atom(), Spec.t() | nil, boolean()) :: :ok
  def focused(_, nil, _), do: Mix.raise("Coverage is disabled in .plumbline.exs.")

  def focused(_, check, agent) do
    {output, code} =
      System.cmd("mix", check.args ++ ["--detail"], env: check.env, stderr_to_stdout: true)

    count = failures(output)

    if count > 0 do
      if agent,
        do: IO.puts(JSON.encode!(%{step: "coverage", status: "fail", test_failures: count}))

      Mix.raise(test_error(count))
    end

    data =
      detail_from(output) || Mix.raise("No coverage detail. Run mix test --cover.\n" <> output)

    status = if code == 0, do: "pass", else: "fail"
    report = Map.merge(data, %{"step" => "coverage", "status" => status})
    IO.puts(if agent, do: JSON.encode!(report), else: format(report))
    if code != 0, do: Mix.raise("Coverage run failed. Check mix test and the threshold.")
    :ok
  end

  @doc "Measure the same Mix total as CI and retain the eligible line counts."
  @spec measure(Spec.t(), function()) :: Observation.t()
  def measure(spec, command) do
    {output, code} =
      command.("mix", spec.args ++ ["--detail"], env: spec.env, stderr_to_stdout: true)

    with {:ok, %Observation{status: :complete} = observation} <-
           decode(spec, %Execution{output: output, exit_code: code}),
         %{"covered" => covered, "total" => total}
         when is_integer(covered) and
                is_integer(total) and covered >= 0 and covered <= total <- detail_from(output) do
      metrics = Map.merge(observation.metrics, %{covered: covered, total: total, exit_code: code})
      %{observation | metrics: metrics}
    else
      {:ok, %Observation{} = incomplete} -> incomplete
      _ -> %Observation{status: :error, findings: ["Incomplete coverage result"]}
    end
  end

  defp detail_from(output) do
    with [record] <- for(@marker <> record <- String.split(output, "\n"), do: record),
         {:ok, data} <- JSON.decode(record) do
      data
    else
      _ -> nil
    end
  end

  @doc "Wrap the native coverage callback for the detailed command only."
  @spec start(String.t(), keyword()) :: (-> term())
  def start(path, opts) do
    finish = NativeCoverage.start(path, opts)

    fn ->
      {:result, rows, []} = :cover.analyse(:coverage, :line)
      report = summarize(rows, opts[:ignore_modules] || [], opts[:summary][:threshold])
      IO.puts("\n" <> @marker <> JSON.encode!(report))
      finish.()
    end
  end

  @doc "Count each module line once and rank files by their number of missed lines."
  @spec summarize(list(), list(), number()) :: map()
  def summarize(rows, ignores, threshold) do
    lines =
      for {{mod, line}, {hit, _}} <- rows, line > 0, reduce: %{} do
        acc -> Map.update(acc, {mod, line}, hit, &max(&1, hit))
      end

    modules =
      lines
      |> Enum.group_by(fn {{mod, _}, _} -> mod end)
      |> Enum.reject(fn {mod, _} -> ignored?(mod, ignores) end)

    total = Enum.sum_by(modules, fn {_, entries} -> length(entries) end)

    missed =
      for {mod, entries} <- modules, {{_, line}, 0} <- entries, do: {mod, line}

    covered = total - length(missed)
    percent = if total == 0, do: 100.0, else: Float.round(covered / total * 100, 2)

    %{
      covered: covered,
      total: total,
      percent: percent,
      threshold: threshold,
      gap: max(0, ceil(total * threshold / 100) - covered),
      files: files(missed)
    }
  end

  defp ignored?(mod, ignores) do
    Enum.any?(ignores, fn
      %Regex{} = pattern -> Regex.match?(pattern, inspect(mod))
      other -> mod == other
    end)
  end

  defp files(missed) do
    missed
    |> Enum.group_by(fn {mod, _} -> source(mod) end, &elem(&1, 1))
    |> Enum.map(fn {path, lines} ->
      unique = lines |> Enum.uniq() |> Enum.sort()
      %{path: path, missed: length(unique), lines: ranges(unique)}
    end)
    |> Enum.sort_by(&{-&1.missed, &1.path})
  end

  defp source(mod) do
    case mod.module_info(:compile)[:source] do
      nil -> inspect(mod)
      path -> Path.relative_to_cwd(to_string(path))
    end
  end

  defp ranges(lines) do
    lines
    |> Enum.with_index()
    |> Enum.chunk_by(fn {line, i} -> line - i end)
    |> Enum.map_join(",", fn
      [{n, _}] -> to_string(n)
      [{first, _} | rest] -> "#{first}-#{elem(List.last(rest), 0)}"
    end)
  end

  defp format(report) do
    header =
      "Coverage #{report["status"]} · #{report["covered"]}/#{report["total"]} (#{report["percent"]}%) · target #{report["threshold"]}% · #{report["gap"]} more lines needed"

    rows =
      for file <- report["files"],
          do: "#{file["path"]}  #{file["missed"]} missed  #{file["lines"]}"

    Enum.join([header | rows], "\n")
  end

  @impl true
  @spec gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil
  def gap(_, %{metrics: %{"test_failures" => count}}, _) when count > 0, do: test_error(count)

  def gap({_, %{settings: %{threshold: threshold}}}, result, floor) do
    minimum = max(floor || 90, threshold)
    percent = get_in(result, [:metrics, "line_percent"])

    cond do
      is_nil(percent) -> "Check mix test and rerun mix plumbline.ci for a coverage total."
      percent < minimum -> "Raise coverage from #{percent}% to at least #{minimum}%."
      true -> nil
    end
  end

  def gap(_, _, _), do: nil

  @impl true
  @spec progress(Spec.t()) :: String.t()
  def progress(%{settings: %{threshold: value}}), do: " · minimum #{value}%"
  def progress(_), do: ""

  @impl true
  @spec detail(map() | nil) :: String.t()
  def detail(nil), do: ""
  def detail(report), do: " · #{coverage_summary(report)}"

  defp coverage_summary(%{previous_coverage: pct}), do: total(pct) <> " (stale)"
  defp coverage_summary(%{coverage: nil}), do: "no local measurement"
  defp coverage_summary(%{coverage: pct}), do: total(pct)
  defp total(pct), do: "last CI " <> :erlang.float_to_binary(pct * 1.0, decimals: 2) <> "%"
end
