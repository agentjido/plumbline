# Adapted from Covenant.Mutate.Workdir (82daa23). See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Plugins.Mutation.Workdir do
  @moduledoc false
  @omit ~w(tmp cover doc .lexical .expert erl_crash.dump priv/plts)
  @skip ~w(.git .elixir_ls)

  @doc "Keep the working copy separate from the BEAMs and the original project."
  @spec with_copy((Path.t() -> term())) :: term()
  def with_copy(fun) do
    root = File.cwd!()
    base = System.tmp_dir!() |> Path.expand()

    if String.starts_with?(base <> "/", root <> "/") and
         not String.starts_with?(base <> "/", root <> "/tmp/"),
       do: raise(ArgumentError, "set TMPDIR outside the project or under tmp/")

    suffix = Base.url_encode64(:crypto.strong_rand_bytes(9))
    dir = Path.join(base, "plumbline-#{suffix}")
    File.mkdir!(dir)

    try do
      File.chmod!(dir, 0o700)
      project = Path.join(dir, "project")
      copy(root, project, root, project)
      File.mkdir!(Path.join(project, "tmp"))
      fun.(dir)
    after
      remove(dir)
    end
  end

  @doc false
  @spec remove(Path.t()) :: :ok
  def remove(dir) do
    case File.rm_rf(dir) do
      {:ok, _} ->
        :ok

      {:error, _, _} ->
        unlock(dir)
        File.rm_rf!(dir)
        :ok
    end
  end

  # A test can leave read-only fixtures. Never follow a link to the project.
  defp unlock(path) do
    with {:ok, %{type: :directory}} <- File.lstat(path),
         :ok <- File.chmod(path, 0o700),
         {:ok, names} <- File.ls(path) do
      Enum.each(names, &unlock(Path.join(path, &1)))
    end
  end

  defp copy(src, dst, root, project) do
    case File.lstat!(src).type do
      :directory ->
        File.mkdir!(dst)

        for entry <- File.ls!(src),
            entry not in @skip,
            path = Path.join(src, entry),
            Path.relative_to(path, root) not in @omit do
          target = Path.join(dst, entry)

          copy_entry(entry, path, target, root, project)
        end

      :regular ->
        File.cp!(src, dst)

      :symlink ->
        resolved = Path.expand(File.read_link!(src), Path.dirname(src))

        link =
          case Path.relative_to(resolved, root) do
            ^resolved -> resolved
            path -> Path.join(project, path)
          end

        File.ln_s!(link, dst)

      _ ->
        :ok
    end
  end

  defp copy_entry(entry, path, target, root, project) do
    if entry == "node_modules" or
         (entry in ["_build", "deps"] and File.regular?(Path.join(Path.dirname(path), "mix.exs"))) do
      File.ln_s!(path, target)
    else
      copy(path, target, root, project)
    end
  end
end
