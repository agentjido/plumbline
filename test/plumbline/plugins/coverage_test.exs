defmodule Plumbline.Plugins.CoverageTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: ReportTask
  alias Mix.Tasks.Plumbline.Ci
  alias Plumbline.Plan
  alias Plumbline.Plugins.Coverage
  alias Plumbline.Report
  alias Plumbline.Runner

  @moduletag :tmp_dir

  test "the report shows the last local measurement separately from policy", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      report = capture_io(fn -> ReportTask.run(["--report"]) end)
      assert report =~ "test line coverage >= 90% · baseline · no local measurement"

      capture_io(fn ->
        assert run("| 95.00% | Total |\n| \e[32m93.80%\e[0m | Total |\n").coverage == 93.8
      end)

      refute File.exists?("cover/plumbline.txt")
      assert %{coverage: 93.8} = Plumbline.Runner.report()
      File.write!(".plumbline.exs", "[coverage: [threshold: 94]]")

      assert %{state: :stale, coverage: nil} = Plumbline.Runner.report()

      assert capture_io(fn -> ReportTask.run(["--report"]) end) =~
               "test line coverage >= 94% · .plumbline.exs · last CI 93.80% (stale)"

      assert %{spec: %{args: ["plumbline.coverage", "94"]}} =
               Enum.find(Plan.executions(Plan.current()), &(&1.provider == Coverage))

      File.write!(".plumbline.exs", "[coverage: false]")

      assert capture_io(fn -> ReportTask.run(["--report"]) end) =~
               ~r/off +coverage +\.plumbline.exs/

      refute Enum.any?(Plan.executions(Plan.current()), &(&1.provider == Coverage))
    end)
  end

  test "a stale report keeps the historical total from the run it read", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      capture_io(fn -> run("| 92.50% | Total |") end)
      File.touch!("mix.lock")
      stale = Plumbline.Runner.report()
      assert stale.state == :stale
      assert stale.observations == %{}
      assert stale.coverage == nil
      assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
      entry = List.keyfind(stale.plan, :coverage, 0)

      capture_io(fn -> run("| 98.00% | Total |") end)
      assert Plumbline.Runner.report().coverage == 98.0
      assert Report.describe(entry, stale) =~ "last CI 92.50% (stale)"
      refute Map.has_key?(Report.agent(stale), :previous_coverage)
    end)
  end

  test "a missing total fails the check and clears a stale measurement", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      capture_io(fn -> assert run("| 99.00% | Total |").coverage == 99.0 end)

      assert capture_io(:stderr, fn ->
               capture_io(fn -> assert run("no tests").failures == ["coverage"] end)
             end) =~ "No line coverage total"

      assert Plumbline.Runner.report().coverage == nil
      assert capture_io(fn -> ReportTask.run(["--report"]) end) =~ "no local measurement"
    end)
  end

  test "an advisory percentage cannot hide a failing suite", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.mkdir_p!("test/plumbline")
      File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough readable\n")

      run = fn prefix ->
        Ci.run_plan(Plan.current(), fn
          "mix", ["plumbline.coverage" | _], _ -> {prefix <> "| 87.00% | Total |", 3}
          _, _, _ -> {"", 0}
        end)
      end

      capture_io(fn -> assert :ok == run.("") end)
      assert %{advisories: ["coverage"], failures: [], coverage: 87.0} = Plumbline.Runner.report()

      capture_io(fn ->
        assert_raise Mix.Error, ~r/failed checks: coverage/, fn ->
          run.("PLUMBLINE_TEST_FAILURES 4\n")
        end
      end)

      report = Plumbline.Runner.report()

      assert %{failures: ["coverage"], advisories: [], measured: :readable, coverage: nil} =
               report

      assert report.next =~ "4 tests failed during coverage"
      assert Report.agent(report).observations["coverage"].metrics == %{"test_failures" => 4}
      assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "CI         FAIL"
      refute Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Raise coverage"
      assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    end)
  end

  defp run(output), do: Runner.run(Plan.current(), fn _, _, _ -> {output, 0} end)

  test "reject thresholds outside the percentage range" do
    for invalid <- [-1, 101, "90"] do
      assert_raise Mix.Error, ~r/threshold/, fn -> Coverage.check(threshold: invalid) end
    end
  end
end
