defmodule Plumbline.CoverageReportTest do
  use ExUnit.Case

  alias Plumbline.CoverageReport
  alias Plumbline.Plan

  test "count unique module lines, merge hits and omit generated and ignored code" do
    rows = [
      {{Plan, 0}, {0, 1}},
      {{Plan, 1}, {0, 1}},
      {{Plan, 1}, {1, 0}},
      {{Plan, 1}, {0, 1}},
      {{Plan, 2}, {0, 1}},
      {{Plan, 3}, {0, 1}},
      {{Plan, 6}, {0, 1}},
      {{CoverageReport, 8}, {0, 1}},
      {{__MODULE__, 1}, {0, 1}}
    ]

    assert %{total: 4, covered: 1, percent: 25.0, gap: 2, files: [file]} =
             CoverageReport.summarize(rows, [__MODULE__, ~r/CoverageReport$/], 62.5)

    assert file == %{path: "lib/plumbline/plan.ex", missed: 3, lines: "2-3,6"}
  end

  test "report files by missed count, then path, even when above target" do
    rows = for mod <- [Plan, CoverageReport], n <- 1..4, do: {{mod, n}, {1, 0}}
    missed = [{{Plan, 5}, {0, 1}}, {{CoverageReport, 6}, {0, 1}}]
    report = CoverageReport.summarize(rows ++ missed, [], 75)
    assert report.gap == 0

    assert Enum.map(report.files, & &1.path) ==
             ~w(lib/plumbline/coverage_report.ex lib/plumbline/plan.ex)

    assert report == CoverageReport.summarize(Enum.reverse(rows ++ missed), [], 75)
  end

  @tag :tmp_dir
  test "disabled coverage does not run tests", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", "[coverage: false]")
      assert_raise Mix.Error, ~r/disabled/, fn -> CoverageReport.run(true) end
    end)
  end
end
