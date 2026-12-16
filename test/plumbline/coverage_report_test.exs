defmodule Plumbline.CoverageReportTest do
  use ExUnit.Case

  alias Mix.Tasks.Plumbline, as: Report
  alias Plumbline.Plan
  alias Plumbline.Plugins.Coverage

  test "count unique module lines, merge hits and omit generated and ignored code" do
    rows = [
      {{Plan, 0}, {0, 1}},
      {{Plan, 1}, {0, 1}},
      {{Plan, 1}, {1, 0}},
      {{Plan, 1}, {0, 1}},
      {{Plan, 2}, {0, 1}},
      {{Plan, 3}, {0, 1}},
      {{Plan, 6}, {0, 1}},
      {{Coverage, 8}, {0, 1}},
      {{__MODULE__, 1}, {0, 1}}
    ]

    assert %{total: 4, covered: 1, percent: 25.0, gap: 2, files: [file]} =
             Coverage.summarize(rows, [__MODULE__, ~r/Coverage$/], 62.5)

    assert file == %{path: "lib/plumbline/plan.ex", missed: 3, lines: "2-3,6"}
  end

  test "report files by missed count, then path, even when above target" do
    rows = for mod <- [Plan, Coverage], n <- 1..4, do: {{mod, n}, {1, 0}}
    missed = [{{Plan, 5}, {0, 1}}, {{Coverage, 6}, {0, 1}}]
    report = Coverage.summarize(rows ++ missed, [], 75)
    assert report.gap == 0

    assert Enum.map(report.files, & &1.path) ==
             ~w(lib/plumbline/plan.ex lib/plumbline/plugins/coverage.ex)

    assert report == Coverage.summarize(Enum.reverse(rows ++ missed), [], 75)
  end

  @tag :tmp_dir
  test "disabled coverage does not run tests", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", "[coverage: false]")

      assert_raise Mix.Error, ~r/disabled/, fn ->
        Report.run(["--only", "coverage", "--agent"])
      end
    end)
  end
end
