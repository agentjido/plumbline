defmodule Plumbline.ToolTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: ReportTask

  alias Plumbline.Contract.Context
  alias Plumbline.Evidence
  alias Plumbline.EvidenceHelper
  alias Plumbline.Plan

  @moduletag :tmp_dir

  test "required tools appear in the report and CI in stable order", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", "[reach: true, ex_dna: true, covenant: true]")
      report = capture_io(fn -> ReportTask.run(["--report"]) end)
      assert report =~ ~r/on +ex_dna +no duplicate blocks/
      assert report =~ ~r/on +obligations +Behavioral obligations/
      refute report =~ "covenant.check"
      assert report =~ ~r/on +reach +no architecture violations/

      plan = Plan.current()
      failures = ~w(ex_dna reach.check obligations)
      tools = Enum.filter(Plan.executions(plan), &(&1.id in failures))
      assert Enum.map(tools, & &1.id) == failures

      assert Enum.map(tools, & &1.spec.args) == [
               ~w(ex_dna --max-clones 0),
               ~w(reach.check --arch),
               ["plumbline.step", "obligations", "[]"]
             ]

      assessment = EvidenceHelper.assess(plan, failures, 97.0)

      for %{spec: %{args: args}} <- Enum.take(tools, 2) do
        assert Enum.any?(assessment.suggestions, &String.contains?(&1, Enum.join(args, " ")))
      end

      File.write!(".plumbline.exs", "[reach: false, credo: false, ex_dna: true, covenant: true]")
      ids = for check <- Plan.executions(Plan.current()), check.id in failures, do: check.id
      assert ids == ~w(ex_dna obligations)
    end)
  end

  test "the old switch and dependency select one native step with all required IDs" do
    context = %{Context.current() | deps: [:covenant]}
    assert Plumbline.Catalog.overrides([], context) == [obligations: true]
    settings = [obligations: [enabled: true, required: ["price.I1"]]]
    assert Plumbline.Catalog.overrides([covenant: true] ++ settings, context) == settings

    assert_raise Mix.Error, ~r/Use obligations/, fn ->
      Plumbline.Catalog.overrides([covenant: :invalid], context)
    end
  end

  test "tool settings and contracts affect the report but generated results do not", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      plan = Plan.current()
      File.mkdir_p!("test/contracts")

      for path <- ~w(.ex_dna.exs .reach.exs test/contracts/tune.obligations.md) do
        before = Evidence.fingerprint(plan)
        File.touch!(path)
        refute before == Evidence.fingerprint(plan)
      end

      before = Evidence.fingerprint(plan)
      File.write!("test/contracts/coverage.json", "{}")
      assert before == Evidence.fingerprint(plan)
    end)
  end
end
