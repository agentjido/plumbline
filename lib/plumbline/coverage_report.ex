defmodule Plumbline.CoverageReport do
  @moduledoc "Locate missed lines in the same native Mix run that measures coverage."

  alias Mix.Tasks.Test.Coverage, as: NativeCoverage
  alias Plumbline.Plan

  @marker "PLUMBLINE_COVERAGE "

  @doc "Run a focused test suite in the test environment without replacing full CI evidence."
  @spec run(boolean()) :: :ok
  def run(agent) do
    {_, _, check} = List.keyfind(Plan.current(), :coverage, 0)
    if is_nil(check), do: Mix.raise("Coverage is disabled in .plumbline.exs.")
    {args, _} = check

    {output, code} =
      System.cmd("mix", args ++ ["--detail"], env: [{"MIX_ENV", "test"}], stderr_to_stdout: true)

    line = output |> String.split("\n") |> Enum.find(&String.starts_with?(&1, @marker))
    unless line, do: Mix.raise("No coverage detail. Run mix test --cover.\n" <> output)
    data = line |> String.replace_prefix(@marker, "") |> JSON.decode!()
    status = if code == 0, do: "pass", else: "fail"
    report = Map.merge(data, %{"step" => "coverage", "status" => status})
    IO.puts(if agent, do: JSON.encode!(report), else: format(report))
    if code != 0, do: Mix.raise("Coverage run failed. Check mix test and the threshold.")
    :ok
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
end
