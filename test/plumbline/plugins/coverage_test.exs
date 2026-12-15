defmodule Plumbline.Plugins.CoverageTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: Report
  alias Plumbline.Plugins.Coverage

  @moduletag :tmp_dir

  test "the report shows the last local measurement separately from policy", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      report = capture_io(fn -> Report.run(["--report"]) end)
      assert report =~ "test line coverage >= 90% · baseline · no local measurement"
      assert 0 == Coverage.record("| 95.00% | Total |\n| \e[32m93.80%\e[0m | Total |\n", 0)
      File.write!(".plumbline.exs", "[coverage: [threshold: 94]]")

      assert capture_io(fn -> Report.run(["--report"]) end) =~
               "test line coverage >= 94% · .plumbline.exs · last CI 93.80%"

      assert {["plumbline.coverage", "94"], _} =
               Enum.find(Plumbline.checks(), fn {args, _} -> hd(args) == "plumbline.coverage" end)

      File.write!(".plumbline.exs", "[coverage: false]")
      assert capture_io(fn -> Report.run(["--report"]) end) =~ ~r/off +coverage +\.plumbline.exs/
      refute Enum.any?(Plumbline.checks(), fn {args, _} -> hd(args) == "plumbline.coverage" end)
    end)
  end

  test "a missing total fails the check and clears a stale measurement", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      assert 0 == Coverage.record("| 99.00% | Total |", 0)

      assert capture_io(:stderr, fn -> assert 1 == Coverage.record("no tests", 0) end) =~
               "No line coverage total"

      assert Coverage.last_result() == "no local measurement"
    end)
  end

  test "reject thresholds outside the percentage range" do
    for invalid <- [-1, 101, "90"] do
      assert_raise Mix.Error, ~r/threshold/, fn -> Coverage.check(threshold: invalid) end
    end
  end
end
