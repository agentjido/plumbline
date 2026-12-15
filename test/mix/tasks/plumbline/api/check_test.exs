defmodule Mix.Tasks.Plumbline.Api.CheckTest do
  use ExUnit.Case

  alias Mix.Tasks.Plumbline.Api.Check

  @paths ~w(test/plumbline/one_test.exs test/plumbline/two_test.exs)

  test "selects only API cases and restores the suite callbacks" do
    original = ExUnit.configuration()[:after_suite]
    assert :ok == Check.run(@paths, suite(3, 1, 0))
    assert ExUnit.configuration()[:after_suite] == original
  end

  test "rejects missing results, skipped tests and too few cases" do
    assert_raise Mix.Error, ~r/through mix plumbline.ci/, fn -> Check.run([]) end

    assert_raise Mix.Error, ~r/No API test result/, fn ->
      Check.run(@paths, fn _, _ -> :ok end)
    end

    for run <- [suite(2, 0, 1), suite(2, 1, 0)] do
      assert_raise Mix.Error, ~r/Run every public_api/, fn -> Check.run(@paths, run) end
    end
  end

  defp suite(total, excluded, skipped) do
    fn "test", ["--only", "plumbline_api" | paths] ->
      assert paths == @paths
      [report | _] = ExUnit.configuration()[:after_suite]
      report.(%{total: total, excluded: excluded, skipped: skipped})
    end
  end
end
