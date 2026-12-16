defmodule Plumbline.CredoTest do
  use ExUnit.Case

  alias Plumbline.Credo, as: Pack
  alias Plumbline.Credo.Check.Refactor.MaxFileLength
  alias Plumbline.Ladder
  alias Plumbline.Plan
  alias Plumbline.Plugin

  @moduletag :tmp_dir

  defmodule SecondRule do
    use Credo.Check,
      category: :refactor,
      base_priority: :high,
      explanations: [check: "Detect the test marker."]

    @impl true
    def run(%SourceFile{} = file, params) do
      if String.contains?(SourceFile.source(file), "fixture-marker") do
        [
          format_issue(IssueMeta.for(file, params),
            line_no: 1,
            message: "Remove the test marker."
          )
        ]
      else
        []
      end
    end
  end

  defmodule FuturePack do
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: {:credo, :maintainability, Enum.concat(Pack.rules(), [SecondRule])}
  end

  test "the local pack has one identity and keeps its original tuple" do
    assert [MaxFileLength | _] = Pack.rules()
    refute SecondRule in Pack.rules()

    for key <- [:plumbline_credo, :maintainability, Plumbline.Plugins.Maintainability] do
      assert Plugin.resolve(key) == {:credo, :maintainability, Pack.rules()}
      assert Plumbline.checks([key]) == Plumbline.checks([])
    end
  end

  test "a test-only second rule can fail and be excluded in the same extra pass" do
    {:ok, _} = Application.ensure_all_started(:credo)
    file = Credo.SourceFile.parse("# fixture-marker\n:ok\n", "lib/example.ex")
    clean = Credo.SourceFile.parse(":ok\n", "lib/clean.ex")
    assert [] == MaxFileLength.run(file, [])
    assert [] == SecondRule.run(clean, [])

    assert [%{check: SecondRule, line_no: 1, message: "Remove the test marker."}] =
             SecondRule.run(file, [])

    for {opts, expected} <- [
          {[], Enum.concat(Pack.rules(), [SecondRule])},
          {[exclude: [SecondRule]], Pack.rules()}
        ] do
      pack = Plugin.resolve(FuturePack, opts)

      plan =
        List.keyreplace(
          Plan.preview([]),
          :maintainability,
          0,
          {:maintainability, "fixture", pack}
        )

      assert Plumbline.rules_for(plan) == Enum.map(expected, &{&1, exit_status: 1})
      commands = Plan.executions(plan)
      assert [%{spec: spec}] = Enum.filter(commands, &(&1.id == "credo.extra"))
      assert Enum.count(commands, &(&1.id == "credo")) == 1

      assert spec.env == [
               {"PLUMBLINE_CREDO_RULES", Enum.map_join(expected, "\n", &Atom.to_string/1)}
             ]
    end
  end

  test "both opt-outs leave the host and upstream packs enabled", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      lock = %{through: :readable, floor: nil}

      assert %{failures: ["credo.extra", "standard.lock"], measured: :build} =
               Ladder.assess(Plan.current(), {:measured, ["credo.extra"], 94}, lock)

      for key <- [:maintainability, :plumbline_credo] do
        File.write!(".plumbline.exs", "[#{key}: false]")
        rules = Plumbline.credo_rules()
        assert length(rules) == 28
        refute Keyword.has_key?(rules, MaxFileLength)
        assert {~w(credo --strict), "strict"} in Plumbline.checks()
        assert Ladder.assess(Plan.current(), {:measured, [], 94}, lock).failures == []
      end

      File.write!(".plumbline.exs", "[credo: false]")
      assert Plumbline.credo_rules() == []
      refute Enum.any?(Plan.executions(Plan.current()), &(&1.id in ["credo", "credo.extra"]))

      File.write!(".plumbline.exs", "[plumbline_credo: false, maintainability: true]")
      assert_raise Mix.Error, ~r/Duplicate .*maintainability/, &Plan.current/0
    end)
  end

  test "invalid and empty local selections name the pack" do
    assert_raise Mix.Error, ~r/Unknown Credo rule.*plumbline.credo/, fn ->
      Plugin.resolve(:plumbline_credo, exclude: [SecondRule])
    end

    assert_raise Mix.Error, ~r/All rules excluded.*plumbline_credo: false/, fn ->
      Plugin.resolve(:plumbline_credo, exclude: Pack.rules())
    end
  end
end
