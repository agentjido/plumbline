defmodule Mix.Tasks.Plumbline.Api.CheckTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Api.Check

  @paths ~w(test/plumbline/one_test.exs test/plumbline/two_test.exs)

  test "selects only API cases and leaves the parent suite unchanged" do
    original = ExUnit.configuration()[:after_suite]
    output = capture_io(fn -> assert :ok == Check.run(@paths, suite(["pass", "pass"])) end)
    assert output =~ "API contracts passed: 2"
    assert ExUnit.configuration()[:after_suite] == original
  end

  test "rejects missing results, skipped tests and a failed suite" do
    assert_raise Mix.Error, ~r/through mix plumbline.ci/, fn -> Check.run([]) end
    assert_raise Mix.Error, ~r/No API test result/, fn -> Check.run(@paths, suite([])) end

    for run <- [suite(["pass", "skip"]), suite(["pass"]), suite(["pass", "pass"], 1)] do
      assert_raise Mix.Error, ~r/Run every public_api/, fn -> Check.run(@paths, run) end
    end
  end

  defp suite(states, exit_code \\ 0) do
    fn "mix",
       [
         "test",
         "--seed",
         "0",
         "--formatter",
         "Plumbline.TestEvents",
         "--only",
         "plumbline_api" | paths
       ],
       opts ->
      assert paths == @paths
      assert {"MIX_ENV", "test"} in opts[:env]
      assert {"PLUMBLINE_BASE_LOCK", nil} in opts[:env]

      output =
        Enum.map_join(Enum.zip(paths, states), "\n", fn {path, state} ->
          "PLUMBLINE_TEST " <>
            JSON.encode!(%{file: path, status: state, api_module: "Demo", name: "api", line: 1})
        end)

      {output, exit_code}
    end
  end
end
