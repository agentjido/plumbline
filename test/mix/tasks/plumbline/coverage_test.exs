defmodule Mix.Tasks.Plumbline.CoverageTest do
  use ExUnit.Case
  alias Mix.Tasks.Plumbline.Coverage

  test "Mix receives the selected threshold only for the isolated test run" do
    original = Mix.Project.config()[:test_coverage]

    assert :ok ==
             Coverage.run(["92.5"], fn "test", ["--cover", "--seed", "0" | filters] ->
               exclusions = Enum.chunk_every(filters, 2)

               assert ["--exclude", "plumbline_api:test/plumbline/api/plumbline_test.exs"] in exclusions

               refute ["--exclude", "plumbline_api:test/plumbline/ladder_test.exs"] in exclusions
               opts = Mix.Project.config()[:test_coverage]
               assert opts[:summary] == [threshold: 92.5]
               assert opts[:tool] == Mix.Tasks.Test.Coverage
               assert opts[:export] == nil
             end)

    assert Mix.Project.config()[:test_coverage] == original
  end

  @tag :tmp_dir
  test "an ordinary package runs the full coverage suite", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      assert :ok == Coverage.run(["90"], fn "test", ["--cover", "--seed", "0"] -> :ok end)
    end)
  end

  test "reject malformed arguments" do
    assert_raise Mix.Error, ~r/Invalid coverage/, fn -> Coverage.run(["101"]) end
    assert_raise Mix.Error, ~r/through mix plumbline.ci/, fn -> Coverage.run([]) end
  end
end
