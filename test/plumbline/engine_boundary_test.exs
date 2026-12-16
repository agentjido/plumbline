defmodule Plumbline.EngineBoundaryTest do
  use ExUnit.Case, async: true

  @engine [
    Plumbline,
    Plumbline.Configuration,
    Plumbline.Plan,
    Plumbline.Runner,
    Plumbline.Executor,
    Plumbline.Evidence,
    Plumbline.Ladder,
    Plumbline.Repairs,
    Mix.Tasks.Plumbline,
    Mix.Tasks.Plumbline.Ci,
    Mix.Tasks.Plumbline.Step
  ]

  @tools ~w(compile format unused_deps deps.unlock xref credo credo.extra maintainability
            plumbline_credo coverage doctor package_rules inventory dialyzer ex_dna covenant
            covenant.check reach reach.check plumbline.coverage plumbline.package_rules
            plumbline.inventory line_percent max_cycles --fail-above --strict --config-file
            PLUMBLINE_CREDO_RULES PLUMBLINE_DOCTOR_RUN PLUMBLINE_BASE_LOCK)

  test "the engine imports no concrete provider or reporter" do
    for module <- @engine do
      # Cover replaces :code.which/1 with a marker. Inspect the actual compiled module.
      {^module, beam, _} = :code.get_object_code(module)
      {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(beam, [:imports])

      for {dependency, _, _} <- imports do
        refute concrete?(inspect(dependency)), "#{inspect(module)} calls #{inspect(dependency)}"
      end
    end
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

    assert violations("Plumbline.Catalog.id(entry)") == []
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
                                 Plumbline.Inventory Credo Doctor))
  end
end
