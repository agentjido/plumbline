defmodule Plumbline.Plugins.Format do
  @moduledoc "Check formatting without editing files."
  @behaviour Plumbline.Plugin

  alias Plumbline.Plugin.{Context, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    Keyword.validate!(opts, [])

    selected =
      case inputs() do
        {:ok, paths} -> Enum.map(paths, &{:path, Path.relative_to_cwd(&1)})
        :unknown -> :unknown
      end

    {:ok, %{Spec.command(check()) | inputs: selected}}
  end

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check do
    {~w(format --check-formatted), "project formatter and plugins"}
  end

  @doc "Expand the formatter's file patterns without executing project code on a report read."
  @spec inputs() :: {:ok, [Path.t()]} | :unknown
  def inputs, do: collect([Path.expand(".formatter.exs")], %{})

  defp collect([], selections) do
    {:ok, Enum.flat_map(selections, fn {path, files} -> [path | files] end)}
  end

  defp collect([path | rest], selections) do
    if Map.has_key?(selections, path) or not File.regular?(path) do
      collect(rest, selections)
    else
      case selection(path) do
        {:ok, inputs, subs} ->
          collect(subs ++ rest, Map.put(selections, path, inputs))

        :unknown ->
          :unknown
      end
    end
  end

  defp selection(path) do
    root = Path.dirname(path)

    with {:ok, ast} <- Code.string_to_quoted(File.read!(path)),
         opts = options(ast),
         true <- Keyword.keyword?(opts),
         {:ok, inputs} <- expand(opts[:inputs], root, true),
         {:ok, excludes} <- expand(opts[:excludes], root, true),
         {:ok, subs} <- expand(opts[:subdirectories], root, false) do
      excluded = MapSet.new(excludes)
      files = Enum.reject(inputs, &MapSet.member?(excluded, &1))
      {:ok, files, Enum.map(subs, &Path.join(&1, ".formatter.exs"))}
    else
      _ -> :unknown
    end
  end

  defp options({:__block__, _, expressions}), do: List.last(expressions, [])
  defp options(ast), do: ast

  defp expand({sigil, _, [{:<<>>, _, [words]}, modifiers]}, root, dot)
       when sigil in [:sigil_w, :sigil_W] and is_binary(words) and modifiers in [[], [?s]] do
    literal = if sigil == :sigil_w, do: Macro.unescape_string(words), else: words
    expand(String.split(literal), root, dot)
  rescue
    ArgumentError -> :unknown
  end

  defp expand(value, root, dot) do
    patterns = List.wrap(value)

    if Enum.all?(patterns, &is_binary/1) do
      {:ok, Enum.flat_map(patterns, &Path.wildcard(Path.expand(&1, root), match_dot: dot))}
    else
      :unknown
    end
  end
end
