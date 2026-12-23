defmodule Plumbline.Plugins.PackageScope do
  @moduledoc false

  # Match Hex's default files without requiring the Hex archive at runtime.
  @defaults ~w(lib priv .formatter.exs mix.exs README* readme* LICENSE* license*
               CHANGELOG* changelog* src c_src Makefile*)

  @doc "Keep compiled modules whose source belongs to the package."
  @spec select!([item], (item -> Path.t())) :: [item] when item: var
  def select!(items, source) do
    package = Mix.Project.config()[:package] || []
    files = package[:files] || @defaults
    excluded = package[:exclude_patterns] || []

    paths =
      for pattern <- files,
          path <- Path.wildcard(pattern, match_dot: true),
          into: MapSet.new(),
          do: Path.expand(path)

    selected =
      Enum.filter(items, fn item ->
        path = Path.expand(source.(item))
        listed?(paths, path) and not Enum.any?(excluded, &(Path.relative_to_cwd(path) =~ &1))
      end)

    if selected == [],
      do: Mix.raise("No compiled modules match the package files. Check :package in mix.exs.")

    selected
  end

  defp listed?(paths, path) do
    parent = Path.dirname(path)
    MapSet.member?(paths, path) or (parent != path and listed?(paths, parent))
  end
end
