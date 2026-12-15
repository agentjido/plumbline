defmodule Plumbline.ToolTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: ReportTask

  alias Plumbline.Evidence
  alias Plumbline.Ladder
  alias Plumbline.Plan

  @moduletag :tmp_dir

  test "required tools appear in the report and CI in stable order", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", "[reach: true, ex_dna: true, covenant: true]")
      report = capture_io(fn -> ReportTask.run(["--report"]) end)
      assert report =~ ~r/on +ex_dna +no duplicate blocks/
      assert report =~ ~r/on +covenant +all contract obligations covered/
      assert report =~ ~r/on +reach +no architecture violations/

      commands = [~w(ex_dna --max-clones 0), ~w(covenant.check), ~w(reach.check --arch)]
      fail_tools = fn args -> if args in commands, do: 1, else: 0 end
      failures = Plumbline.review(fail_tools)
      assert failures == ~w(ex_dna covenant.check reach.check)
      assessment = Ladder.assess(Plan.current(), {:measured, failures, 97.0}, nil)

      for args <- commands do
        assert Enum.any?(assessment.suggestions, &String.contains?(&1, Enum.join(args, " ")))
      end

      File.write!(".plumbline.exs", "[reach: false, credo: false, ex_dna: true, covenant: true]")
      assert Plumbline.review(fail_tools) == ~w(ex_dna covenant.check)
    end)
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
