defmodule Plumbline.Plugins.Mix.Test.Coverage do
  @moduledoc false
  alias Mix.Tasks.Test.Coverage, as: MixCoverage
  alias Plumbline.Plugins.Mix.Test.Events

  # The test exit code belongs to ExUnit. Plumbline applies the floor to raw
  # counts, independently of Mix's threshold and rounded terminal summary.
  @doc "Run ExUnit with line coverage and restore the project configuration."
  @spec run() :: term()
  def run do
    original = Mix.Project.config()[:test_coverage]
    Mix.ProjectStack.merge_config(test_coverage: [tool: __MODULE__, original: original])

    try do
      Mix.Task.run("test", ["--cover" | Events.args()] ++ System.argv())
    after
      Mix.ProjectStack.merge_config(test_coverage: original)
    end
  end

  @doc false
  @spec start(Path.t(), keyword()) :: (-> term())
  def start(path, opts) do
    original = opts[:original]
    Mix.ProjectStack.merge_config(test_coverage: original)
    MixCoverage.start(path, original || [])
    fn -> report(original[:ignore_modules] || []) end
  end

  defp report(ignored) do
    with {:result, rows, []} <- :cover.analyse(:coverage, :line) do
      {covered, total, files} = summarize(rows, :cover.modules(), ignored)
      IO.puts("\nPLUMBLINE_LINES #{covered} #{total}")
      IO.puts("PLUMBLINE_FILES " <> JSON.encode!(files))
    end
  end

  # Several expressions can share a line. A hit on any of them covers that line.
  @doc false
  @spec summarize(list(), [module()], [module() | Regex.t()]) ::
          {non_neg_integer(), non_neg_integer(), [map()]}
  def summarize(rows, modules, ignored) do
    lines = lines(rows, modules, ignored)
    covered = Enum.count(lines, fn {_, hits} -> hits > 0 end)
    {covered, map_size(lines), rank(lines)}
  end

  defp lines(rows, modules, ignored) do
    keep =
      for mod <- modules,
          not Enum.any?(ignored, &ignored?(mod, &1)),
          not String.starts_with?(source(mod), "test/support/"),
          into: MapSet.new(),
          do: mod

    for {{mod, line} = key, {hits, _}} <- rows,
        line > 0,
        MapSet.member?(keep, mod),
        reduce: %{} do
      acc -> Map.update(acc, key, hits, &max(&1, hits))
    end
  end

  defp source(mod) do
    mod.module_info(:compile)[:source] |> to_string() |> Path.relative_to_cwd()
  end

  @doc "Rank source files by missed lines and condense adjacent line numbers."
  @spec rank(map()) :: [map()]
  def rank(lines) do
    lines
    |> Enum.group_by(fn {{mod, _}, _} -> source(mod) end)
    |> Enum.map(fn {file, entries} ->
      missing = for {{_, line}, 0} <- entries, uniq: true, do: line

      ranges =
        missing |> Enum.sort() |> Enum.with_index() |> Enum.chunk_by(fn {n, i} -> n - i end)

      %{
        file: file,
        missed: length(missing),
        total: length(entries),
        ranges: Enum.map(ranges, &range/1)
      }
    end)
    |> Enum.reject(&(&1.missed == 0))
    |> Enum.sort_by(&{-&1.missed, &1.file})
  end

  defp range([{line, _}]), do: to_string(line)
  defp range([{first, _} | rest]), do: "#{first}-#{elem(List.last(rest), 0)}"

  @doc "Read the unrounded percentage and file diagnostics from a coverage run."
  @spec reading(String.t()) :: {float() | nil, map()}
  def reading(output) do
    with [[_, hits, total]] <- Regex.scan(~r/^PLUMBLINE_LINES (\d+) (\d+)\r?$/m, output),
         covered = String.to_integer(hits),
         count = String.to_integer(total),
         true <- count > 0 and covered <= count,
         {:ok, files} <- files(output) do
      {100 * covered / count, %{covered: covered, total: count, files: files}}
    else
      _ -> {nil, %{}}
    end
  end

  defp files(output) do
    case Regex.scan(~r/^PLUMBLINE_FILES (.*)$/m, output) do
      [] -> {:ok, []}
      [[_, json]] -> decode_files(JSON.decode(json))
      _ -> :error
    end
  end

  defp decode_files({:ok, files}) when is_list(files) do
    if Enum.all?(files, &valid_file?/1), do: {:ok, files}, else: :error
  end

  defp decode_files(_), do: :error

  defp valid_file?(%{"file" => file, "ranges" => ranges}),
    do: is_binary(file) and is_list(ranges) and Enum.all?(ranges, &is_binary/1)

  defp valid_file?(_), do: false

  defp ignored?(mod, %Regex{} = pattern), do: Regex.match?(pattern, inspect(mod))
  defp ignored?(mod, name), do: mod == name
end
