defmodule Plumbline.EngineBoundaryTest do
  use ExUnit.Case, async: true

  @engine [
    Plumbline,
    Plumbline.Plan,
    Plumbline.Plugin,
    Plumbline.PluginResolver,
    Plumbline.Runner,
    Plumbline.Executor,
    Plumbline.Evidence,
    Plumbline.Ladder,
    Plumbline.Measurement,
    Plumbline.Repairs,
    Mix.Tasks.Plumbline,
    Mix.Tasks.Plumbline.Ci,
    Mix.Tasks.Plumbline.Step
  ]

  @tools ~w(compile format unused_deps deps.unlock xref credo credo.extra
            plumbline_credo coverage doctor package_rules inventory dialyzer ex_dna covenant
            covenant.check reach reach.check plumbline.coverage plumbline.package_rules
            plumbline.inventory line_percent max_cycles --fail-above --strict --config-file
            PLUMBLINE_CREDO_RULES PLUMBLINE_DOCTOR_RUN PLUMBLINE_BASE_LOCK)

  test "command arguments cannot supply a check identity" do
    for module <- [Plumbline, Plumbline.Catalog] do
      refute {:name, 1} in module.__info__(:functions)
    end
  end

  test "module names match the flat source layout" do
    for {module, file} <- [
          {Plumbline.Contract.Context, "contract/context.ex"},
          {Plumbline.Contract.Execution, "contract/execution.ex"},
          {Plumbline.Contract.Observation, "contract/observation.ex"},
          {Plumbline.Contract.Spec, "contract/spec.ex"},
          {Plumbline.PluginResolver, "plugin_resolver.ex"},
          {Plumbline.Credo.MaxFileLength, "credo/max_file_length.ex"}
        ] do
      source = to_string(module.module_info(:compile)[:source])
      assert Path.relative_to(source, Path.expand("../../lib/plumbline", __DIR__)) == file
    end
  end

  test "the engine imports no concrete provider or reporter" do
    for module <- [Plumbline.Report | @engine] do
      for {dependency, _, _} <- imports(module) do
        refute concrete?(inspect(dependency)), "#{inspect(module)} calls #{inspect(dependency)}"
      end
    end
  end

  test "the ladder decides the measured level independently of repair text" do
    refute Enum.any?(imports(Plumbline.Ladder), &match?({Plumbline.Repairs, _, _}, &1))
  end

  test "measurement cannot read project state or the clock" do
    assert Enum.reject(imports(Plumbline.Measurement), &pure?/1) == []

    for call <- [{:erlang, :system_time, 0}, {:erlang, :self, 0}, {DateTime, :utc_now, 0}] do
      refute pure?(call)
    end
  end

  defp pure?({:erlang, name, arity}) do
    name in [:error, :get_module_info, :is_map_key, :map_size] or
      :erl_internal.arith_op(name, arity) or :erl_internal.comp_op(name, arity)
  end

  defp pure?({module, _, _}), do: module in [Access, ArgumentError, Float, Kernel]

  test "library modules have no circular imports" do
    modules = Application.spec(:plumbline, :modules)
    assert Plumbline in modules
    graph = :digraph.new()

    try do
      for mod <- modules, do: :digraph.add_vertex(graph, mod)

      for mod <- modules, {target, _, _} <- imports(mod), target != mod and target in modules do
        :digraph.add_edge(graph, mod, target)
      end

      assert :digraph_utils.cyclic_strong_components(graph) == []
    after
      :digraph.delete(graph)
    end
  end

  # Coverage changes :code.which/1. Read imports from the compiled BEAM.
  defp imports(module) do
    {^module, beam, _} = :code.get_object_code(module)
    {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(beam, [:imports])
    imports
  end

  test "the engine contains no tool-specific aliases, identifiers, flags or fields" do
    for module <- @engine do
      source = module.module_info(:compile)[:source] |> File.read!()
      assert {module, []} == {module, violations(source)}
    end
  end

  test "the guard detects concrete dependencies and indirect dispatch by name" do
    for example <- [
          "alias Plumbline.Plugins.Doctor",
          "import Plumbline.Credo",
          "def check(:xref), do: :ok",
          ~s|def check("credo.extra"), do: :ok|,
          ~s|System.get_env("PLUMBLINE_DOCTOR_RUN")|,
          ~s|data.metrics["line_percent"]|,
          "case args do [_, \"--strict\"] -> true end",
          "~w(credo --strict)"
        ] do
      assert [_ | _] = violations(example), example
    end

    assert violations("Plumbline.Standards.task(key)") == []
    assert violations(~S|"checks passed · reach the next standard"|) == []
  end

  defp violations(source) do
    for node <- Macro.prewalker(Code.string_to_quoted!(source)), specific?(node), uniq: true do
      Macro.to_string(node)
    end
  end

  defp specific?({:__aliases__, _, _} = node), do: concrete?(Macro.to_string(node))

  defp specific?({sigil, _, [{:<<>>, _, [words]}, _]})
       when sigil in [:sigil_w, :sigil_W] and is_binary(words),
       do: Enum.any?(String.split(words), &(&1 in @tools))

  defp specific?(atom) when is_atom(atom), do: Atom.to_string(atom) in @tools
  defp specific?(text) when is_binary(text), do: text in @tools
  defp specific?(_), do: false

  defp concrete?(name) do
    String.starts_with?(name, ~w(Plumbline.Plugins Plumbline.Credo Plumbline.CoverageReport
                                 Plumbline.DoctorReporter Plumbline.PackageRules
                                 Plumbline.Inventory Plumbline.TestEvents Credo Doctor))
  end
end
