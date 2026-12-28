defmodule Plumbline.Plugins.LLM.Workspace do
  @moduledoc false
  alias Plumbline.Plugins.LLM.Specs

  @roots ~w(mix.exs mix.lock .formatter.exs .plumbline.exs .credo.exs .reach.exs .doctor.exs AGENTS.md README.md assets config lib test priv guidance)
  @spec source(Path.t(), [String.t()]) :: map()
  def source(dir, extra \\ []) do
    for name <- Enum.uniq(@roots ++ extra),
        name in extra or File.lstat(Path.join(dir, name)) != {:error, :enoent},
        path <- paths(dir, name),
        into: %{},
        do: {path, Specs.sha(File.read!(Path.join(dir, path)))}
  end

  @spec manifest(Path.t()) :: map()
  def manifest(dir) do
    for file <- File.ls!(dir),
        path <- paths(dir, file),
        into: %{},
        do: {path, Specs.sha(File.read!(Path.join(dir, path)))}
  end

  defp paths(root, name) do
    path = Path.join(root, name)

    case File.lstat!(path) do
      %{type: :directory} -> Enum.flat_map(File.ls!(path), &paths(root, Path.join(name, &1)))
      %{type: :regular, links: 1} -> [name]
      _ -> raise ArgumentError, "Unsafe path #{name}"
    end
  end

  @spec copy(Path.t(), Path.t(), map()) :: map()
  def copy(src, dst, files) do
    File.mkdir!(dst)
    File.chmod!(dst, 0o700)

    for path <- Map.keys(files) do
      dest = Path.join(dst, path)
      File.mkdir_p!(Path.dirname(dest))
      File.cp!(Path.join(src, path), dest)
    end

    ^files = manifest(dst)
  end

  @spec tree(map()) :: String.t()
  def tree(files), do: files |> Enum.sort() |> :erlang.term_to_binary() |> Specs.sha()

  @spec changes(map(), map()) :: [String.t()]
  def changes(a, b),
    do: Enum.filter(Enum.uniq(Map.keys(a) ++ Map.keys(b)), &(a[&1] != b[&1])) |> Enum.sort()

  @spec editable?(String.t()) :: boolean()
  def editable?("lib/" <> path),
    do: Regex.match?(~r/\A(?:[a-zA-Z0-9_]+\/)*[a-zA-Z0-9_]+\.ex\z/, path)

  def editable?(_), do: false

  @spec save(Path.t(), String.t(), term()) :: :ok
  def save(dir, key, data),
    do: File.write!(Path.join(dir, key <> ".json"), JSON.encode!(data) <> "\n", [:exclusive])
end
