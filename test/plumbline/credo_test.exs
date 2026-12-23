defmodule Plumbline.CredoTest do
  use ExUnit.Case

  alias Plumbline.Contract.Context
  alias Plumbline.Credo.MaxFileLength
  alias Plumbline.EvidenceHelper
  alias Plumbline.Plan
  alias Plumbline.Plugin
  alias Plumbline.Plugins.PlumblineCredo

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

  test "the step selects all installed rules and keeps the host command separate" do
    for key <- [:plumbline_credo, PlumblineCredo] do
      assert {["credo", "--strict", "--format", "oneline", "--config-file", path], _} =
               Plugin.resolve(key)

      assert File.regular?(path)
    end

    commands = Plan.executions(Plan.current())

    assert [
             %{id: "credo", spec: %{args: ["credo", "--strict"]}},
             %{id: "plumbline_credo", spec: spec}
           ] =
             Enum.filter(commands, &(hd(&1.spec.args) == "credo"))

    assert [{MaxFileLength, revision} | upstream] = spec.settings.rules
    assert revision == MaxFileLength.module_info(:md5)
    assert length(upstream) == 28

    assert MapSet.new(Keyword.keys(upstream), &Application.get_application/1) ==
             MapSet.new(
               ~w(credo_contrib credo_naming ex_slop jump_credo_checks lex_credo oeditus_credo)a
             )
  end

  test "a test-only second rule can fail and be excluded in the same extra pass" do
    {:ok, _} = Application.ensure_all_started(:credo)
    file = Credo.SourceFile.parse("# fixture-marker\n:ok\n", "lib/example.ex")
    clean = Credo.SourceFile.parse(":ok\n", "lib/clean.ex")
    assert [] == MaxFileLength.run(file, [])
    assert [] == SecondRule.run(clean, [])

    assert [%{check: SecondRule, line_no: 1, message: "Remove the test marker."}] =
             SecondRule.run(file, [])

    context = %{Context.current() | deps: []}

    for {exclude, expected} <- [
          {[], [MaxFileLength, SecondRule]},
          {[SecondRule], [MaxFileLength]}
        ] do
      assert {:ok, spec} =
               PlumblineCredo.plan(context, rules: [SecondRule, SecondRule], exclude: exclude)

      assert Keyword.keys(spec.settings.rules) == expected

      assert spec.env == [
               {"PLUMBLINE_CREDO_RULES", Enum.map_join(expected, "\n", &Atom.to_string/1)}
             ]
    end
  end

  test "the two checks can be disabled independently", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      lock = %{through: :readable, floor: nil}

      assert %{failures: ["plumbline_credo", "standard.lock"], measured: :build} =
               EvidenceHelper.assess(Plan.current(), ["plumbline_credo"], 94, lock)

      File.write!(".plumbline.exs", "[plumbline_credo: false]")
      plan = Plan.current()

      assert {:credo, _, %{args: ["credo", "--strict"], description: "strict"}} =
               List.keyfind(plan, :credo, 0)

      refute Enum.any?(Plan.executions(plan), &(&1.id == "plumbline_credo"))
      assert EvidenceHelper.assess(plan, [], 94, lock).failures == []

      File.write!(".plumbline.exs", "[credo: false]")
      ids = Enum.map(Plan.executions(Plan.current()), & &1.id)
      assert "plumbline_credo" in ids
      refute "credo" in ids
      assert EvidenceHelper.assess(Plan.current(), [], 94, lock).failures == ["standard.lock"]

      File.write!(".plumbline.exs", "[plumbline_credo: false, plumbline_credo: true]")
      assert_raise Mix.Error, ~r/Duplicate/, &Plan.current/0
    end)
  end

  test "invalid and empty selections fail during planning" do
    assert_raise Mix.Error, ~r/Missing Credo check Example.MissingRule/, fn ->
      Plugin.resolve(:plumbline_credo, rules: [Example.MissingRule])
    end

    assert_raise Mix.Error, ~r/keyword list/, fn ->
      Plugin.resolve(:plumbline_credo, packages: false)
    end

    assert_raise Mix.Error, ~r/lists of Credo/, fn ->
      Plugin.resolve(:plumbline_credo, rules: "bad")
    end

    assert_raise Mix.Error, ~r/boolean/, fn ->
      Plugin.resolve(:plumbline_credo, packages: [ex_slop: :bad])
    end

    assert_raise Mix.Error, ~r/Unknown Credo rule.*plumbline.credo/, fn ->
      Plugin.resolve(:plumbline_credo, exclude: [SecondRule])
    end

    assert_raise Mix.Error, ~r/All rules excluded.*plumbline_credo: false/, fn ->
      PlumblineCredo.plan(%{Context.current() | deps: []}, exclude: [MaxFileLength])
    end
  end
end
