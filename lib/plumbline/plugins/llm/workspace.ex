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

  # Mix resolves a path dependency relative to the directory of mix.exs.
  # Keep dependencies outside the project out of the writer's file list.
  @spec siblings() :: %{String.t() => Path.t()}
  def siblings do
    source = File.cwd!()

    for dep <- Mix.Project.config()[:deps] || [],
        opts = elem(dep, tuple_size(dep) - 1),
        is_list(opts),
        path = opts[:path],
        Path.type(path) == :relative,
        target = Path.expand(path),
        not String.starts_with?(target, source <> "/"),
        into: %{} do
      if target == source or String.starts_with?(source, target <> "/") or
           not File.regular?(Path.join(target, "mix.exs")),
         do: raise(ArgumentError, "Expected a sibling Mix project at #{path}")

      {to_string(elem(dep, 0)), target}
    end
  end

  @spec project_path(Path.t(), map()) :: Path.t()
  def project_path(parent, siblings) when map_size(siblings) == 0,
    do: Path.join(parent, "project")

  def project_path(parent, siblings) do
    # Mirror the original directory layout inside the disposable parent.
    project = Path.join(parent, File.cwd!())
    File.mkdir_p!(Path.dirname(project))

    for path <- Enum.sort(Map.values(siblings)),
        link = Path.join(parent, path),
        not File.dir?(link) do
      File.mkdir_p!(Path.dirname(link))
      File.ln_s!(path, link)
    end

    project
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
