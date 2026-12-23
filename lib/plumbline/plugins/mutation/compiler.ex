defmodule Plumbline.Plugins.Mutation.Compiler do
  @moduledoc false
  alias Plumbline.Plugins.Mutation.{Dependencies, Mutator, Target}

  @doc "Compile one change and its callers once. Both suites load these same files."
  @spec prepare(map(), struct() | nil, String.t(), Path.t()) ::
          {:ok, map()} | {:error, String.t()}
  def prepare(_plan, _edit, suite, dir) when suite in ["lynx", "control"] do
    {:ok, dir |> Path.join("beams.json") |> File.read!() |> JSON.decode!()}
  end

  def prepare(plan, edit, "exunit", dir) do
    with {:ok, modules} <- sources(plan, edit),
         {:ok, callers, graph} <- callers(plan, edit, modules) do
      beams =
        for {mod, bytes} <- modules ++ callers do
          File.write!(Path.join(dir, "#{mod}.beam"), bytes)
          Atom.to_string(mod)
        end

      manifest = %{"beams" => Enum.uniq(beams), "dependencies" => Enum.reverse(graph)}
      File.write!(Path.join(dir, "beams.json"), JSON.encode!(manifest))
      {:ok, manifest}
    end
  end

  defp sources(plan, edit) do
    Enum.reduce_while(plan.sources, {:ok, []}, fn file, {:ok, compiled} ->
      change = if edit && file == edit.file, do: edit

      case Mutator.compile(Target.apply(plan.asts[file], change), file) do
        {:ok, modules} -> {:cont, {:ok, compiled ++ modules}}
        error -> {:halt, error}
      end
    end)
  end

  defp callers(plan, edit, modules) do
    paths = affected(plan, edit)

    Enum.reduce_while(paths, {:ok, [], []}, fn file, {:ok, compiled, graph} ->
      fun = fn -> Mutator.compile(Code.string_to_quoted!(File.read!(file), file: file), file) end

      {result, deps} =
        if plan.selective and is_nil(edit),
          do: Dependencies.measure(fun, Enum.map(modules ++ compiled, &elem(&1, 0))),
          else: {fun.(), :all}

      case result do
        {:ok, beams} ->
          entry = %{
            "file" => file,
            "modules" => Enum.map(beams, &inspect(elem(&1, 0))),
            "uses" => if(deps != :all, do: Enum.map(deps, &inspect/1) |> Enum.sort())
          }

          {:cont, {:ok, compiled ++ beams, [entry | graph]}}

        {:error, reason} ->
          {:halt, {:error, "caller #{file} did not compile. #{reason}"}}
      end
    end)
  end

  # Macro providers and uncertain dependencies always use the full caller list.
  @doc false
  @spec affected(map(), struct() | nil) :: [Path.t()]
  def affected(%{selective: true, dependencies: graph} = plan, %{} = edit) when is_list(graph) do
    macro? =
      Enum.any?(Macro.prewalker(plan.asts[edit.file]), fn
        {form, _, _} when form in [:defmacro, :defmacrop, :defguard, :defguardp] -> true
        _ -> false
      end)

    if macro?, do: plan.callers, else: select(graph, [edit.module | edit.modules])
  end

  def affected(plan, _), do: plan.callers

  defp select(graph, changed) do
    selected =
      Enum.filter(graph, fn row ->
        is_nil(row["uses"]) or Enum.any?(row["uses"], &(&1 in changed)) or
          not Enum.all?(row["modules"], &Code.ensure_loaded?(Module.concat([&1])))
      end)

    expanded = Enum.uniq(changed ++ Enum.flat_map(selected, & &1["modules"]))
    if expanded == changed, do: Enum.map(selected, & &1["file"]), else: select(graph, expanded)
  end

  @doc "Require real BEAM files with readable debug information for Lynx."
  @spec verify!([String.t()], Path.t(), boolean()) :: String.t()
  def verify!(beams, dir, load?) do
    if load?, do: Code.prepend_path(dir)

    digests =
      for name <- beams do
        module = String.to_atom(name)
        path = Path.join(dir, "#{name}.beam")

        if load? do
          :code.purge(module)
          {:module, ^module} = :code.load_abs(String.to_charlist(Path.rootname(path)))
        end

        ^path = List.to_string(:code.which(module))
        bytes = File.read!(path)

        {:ok, {^module, [debug_info: {:debug_info_v1, backend, data}]}} =
          :beam_lib.chunks(bytes, [:debug_info])

        {:ok, _} = backend.debug_info(:core_v1, module, data, [])
        {:ok, {^module, md5}} = :beam_lib.md5(bytes)
        ^md5 = module.module_info(:md5)
        {:ok, %{definitions: definitions}} = backend.debug_info(:elixir_v1, module, data, [])
        {module, md5, definitions}
      end

    Target.digest(digests)
  end
end
