defmodule Plumbline.Mutation.Source do
  @moduledoc """
  Locate project modules in the test build. Compile replacements only in
  memory. Keep the exact BEAM files from the clean build for restoration.
  """

  alias Plumbline.Mutation.{Mutant, Mutator}

  @doc "Prepare the selected project sources and optional macro callers in build order."
  @spec prepare!(map()) :: {map(), [Mutant.t()]}
  def prepare!(subject) do
    {:ok, modules} = :application.get_key(Mix.Project.config()[:app], :modules)
    available = Map.new(modules, &{inspect(&1), &1})
    targets = Enum.group_by(subject["modules"], &locate!(available, &1))
    callers = Enum.map(subject["callers"], &caller!/1)
    files = Enum.sort(Map.keys(targets))

    if Enum.any?(callers, &(&1 in files)) or callers != Enum.uniq(callers),
      do: Mix.raise("Each caller must be distinct from every other caller and target.")

    sources = Map.new(files ++ callers, &{&1, parse!(&1)})

    mutants =
      files
      |> Enum.flat_map(
        &Mutator.sites(sources[&1], file: &1, modules: targets[&1], macros: subject["macros"])
      )
      |> Mutator.numbered()

    missing = subject["modules"] -- Enum.flat_map(mutants, &Mutant.modules/1)
    if missing != [], do: Mix.raise("No changes to test in #{Enum.join(missing, ", ")}.")

    originals = Enum.flat_map(files ++ callers, &originals!(sources[&1], &1))
    plan = %{files: files, callers: callers, sources: sources, originals: originals}
    restore!(plan)
    {plan, select!(mutants, subject["only"])}
  end

  defp locate!(available, name) do
    module = available[name] || Mix.raise("Expected a project module. Cannot target #{name}.")

    module.module_info(:compile)
    |> Keyword.fetch!(:source)
    |> to_string()
    |> Path.relative_to_cwd()
    |> local!()
  end

  defp caller!(path) do
    file = local!(path)
    paths = Mix.Project.config()[:elixirc_paths]

    unless file in Mix.Utils.extract_files(paths, ["ex"]),
      do: Mix.raise("Expected a compiled project caller, got #{file}.")

    file
  end

  defp local!(path) do
    with {:ok, local} <- Path.safe_relative(path),
         true <- File.regular?(local) and Path.extname(local) == ".ex" do
      local
    else
      _ -> Mix.raise("Expected a local .ex source in the project. Check #{path}.")
    end
  end

  defp parse!(path) do
    case Mutator.parse(File.read!(path), path) do
      {:ok, ast} -> ast
      {:error, error} -> Mix.raise(error)
    end
  end

  defp originals!(ast, file) do
    case Mutator.compile(ast, Path.expand(file)) do
      {:ok, [_ | _] = modules} -> Enum.map(modules, &beam!(&1, file))
      _ -> Mix.raise("The original #{file} must compile from its syntax tree.")
    end
  end

  defp beam!({module, _}, file) do
    case :code.get_object_code(module) do
      {^module, _, _} = beam -> beam
      :error -> Mix.raise("No original BEAM for #{inspect(module)} in #{file}.")
    end
  end

  defp select!(mutants, []), do: mutants

  defp select!(mutants, ids) do
    selected = Enum.filter(mutants, &(&1.id in ids))
    missing = ids -- Enum.map(selected, & &1.id)
    if missing != [], do: Mix.raise("Unknown mutation IDs #{Enum.join(missing, ", ")}.")
    selected
  end

  @doc "Apply exactly one change, then expand callers against that definition."
  @spec compile(map(), Mutant.t()) :: :ok | {:error, String.t()}
  def compile(plan, mutant) do
    ast = Mutator.apply(plan.sources[mutant.file], mutant)

    with {:ok, _} <- Mutator.compile(ast, Path.expand(mutant.file)) do
      compile_callers(plan.callers, plan.sources)
    end
  end

  defp compile_callers([], _), do: :ok

  defp compile_callers([file | rest], sources) do
    with {:ok, _} <- Mutator.compile(sources[file], Path.expand(file)),
         do: compile_callers(rest, sources)
  end

  @doc "Restore the original versions. Stop if any module still uses the old code."
  @spec restore!(map()) :: :ok
  def restore!(plan) do
    Enum.each(plan.originals, fn {mod, beam, path} ->
      with true <- :code.soft_purge(mod),
           {:module, ^mod} <- :code.load_binary(mod, path, beam),
           true <- :code.soft_purge(mod) do
        :ok
      else
        _ -> Mix.raise("Failed to restore #{inspect(mod)}. Discard the run.")
      end
    end)
  end
end
