defmodule Plumbline.EngineBoundaryTest do
  use ExUnit.Case, async: true

  @engine [
    Plumbline,
    Plumbline.Check,
    Plumbline.Assessment,
    Plumbline.Measurement,
    Plumbline.Standard,
    Plumbline.Plan,
    Plumbline.Plugin,
    Plumbline.PluginResolver,
    Plumbline.Runner,
    Plumbline.Executor,
    Plumbline.Evidence,
    Plumbline.Ladder,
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

  test "the fact evaluator cannot collect evidence or read a clock" do
    allowed = [
      Access,
      ArgumentError,
      Date,
      DateTime,
      Enum,
      Float,
      Kernel,
      Keyword,
      List,
      Map,
      MapSet,
      Regex,
      String,
      String.Chars,
      :elixir_erl_pass,
      :erlang,
      :lists,
      :maps,
      :re,
      Plumbline.Assessment,
      Plumbline.Measurement
    ]

    for module <- [
          Plumbline,
          Plumbline.Check,
          Plumbline.Assessment,
          Plumbline.Measurement,
          Plumbline.Standard
        ],
        {target, function, _} <- imports(module) do
      assert target in allowed

      refute function in [
               :today,
               :utc_today,
               :utc_now,
               :now,
               :system_time,
               :monotonic_time,
               :local_time,
               :timestamp,
               :universal_time
             ]
    end
  end

  @tag :tmp_dir
  test "only the assessment beams are needed to use the library in plain Elixir", %{tmp_dir: dir} do
    for module <- [
          Plumbline,
          Plumbline.Standard,
          Plumbline.Check,
          Plumbline.Assessment,
          Plumbline.Measurement
        ] do
      {^module, beam, _} = :code.get_object_code(module)
      File.write!(Path.join(dir, Atom.to_string(module) <> ".beam"), beam)
    end

    example = """
    alias Plumbline.{Check, Standard, Assessment}
    false = Code.ensure_loaded?(Plumbline.Tune.Project)
    false = File.exists?("mix.exs")
    standard = Standard.new!("api", [Check.new!("available", "up", equals: true)])
    true = standard |> Plumbline.assess(%{"up" => true}) |> Assessment.met?()
    [] = for {name, _, _} <- Application.started_applications(), name in [:mix, :plumbline], do: name
    """

    assert {"", 0} =
             System.cmd("elixir", ["-pa", dir, "-e", example], cd: dir, stderr_to_stdout: true)
  end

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
