defmodule Plumbline.RequiredCiTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Ci
  alias Plumbline.Runner

  @moduletag :tmp_dir
  @lock "test/plumbline/standard.lock"

  setup %{tmp_dir: dir} do
    cwd = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(cwd) end)
    File.mkdir_p!("test/plumbline")
    File.touch!(".formatter.exs")
    :ok
  end

  test "without a lock the full run is still mandatory" do
    capture_io(fn ->
      report = Runner.run_required(fn "mix", _, _ -> {"| 95.00% | Total |", 0} end)
      assert report.measured == :type_checked
      assert report.observations["dialyzer"]
      assert Plumbline.Runner.report().coverage == 95.0
    end)
  end

  test "a partial run keeps standalone checks and preserves the previous full measurement" do
    File.write!(@lock, "plumbline 1\nthrough readable\n")
    File.write!(".plumbline.exs", "[plugins: [Plumbline.EvidenceHelper.Custom]]")
    Plumbline.EvidenceHelper.record([], 96.0)
    saved = File.read!("cover/plumbline-run.json")

    capture_io(fn ->
      report =
        Runner.run_required(fn
          "mix", ["custom"], _ -> {"", 1}
          "mix", _, _ -> {"", 0}
        end)

      assert report.failures == ["Plumbline.EvidenceHelper.Custom"]
      assert report.measured == :readable
      assert report.observations["credo"]
      refute report.observations["coverage"]
      refute report.observations["doctor"]
      refute report.observations["dialyzer"]
      assert File.read!("cover/plumbline-run.json") == saved
    end)
  end

  test "the locked coverage floor still applies and a failed test still blocks" do
    File.write!(@lock, "plumbline 1\nthrough tested\ncoverage 95\n")

    capture_io(fn ->
      report = Runner.run_required(fn _, _, _ -> {"| 94.00% | Total |", 0} end)
      assert report.coverage == 94.0
      assert report.failures == ["standard.lock"]
      refute report.observations["doctor"]

      failed =
        Runner.run_required(fn
          "mix", ["plumbline.coverage" | _], _ -> {"PLUMBLINE_TEST_FAILURES 1\n", 1}
          _, _, _ -> {"", 0}
        end)

      assert "coverage" in failed.failures
      refute File.exists?("cover/plumbline-run.json")
    end)
  end

  test "required CLI checks the approved base before running commands" do
    File.write!("base.lock", "plumbline 1\nthrough readable\n")
    File.write!(@lock, "plumbline 1\nthrough build\n")
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)
    assert_raise Mix.Error, ~r/Restore the approved/, fn -> Ci.run(["--required"]) end
  end

  test "a change during required checks discards the assessment" do
    File.write!(@lock, "plumbline 1\nthrough readable\n")

    capture_io(fn ->
      assert_raise Mix.Error, ~r/Inputs changed/, fn ->
        Runner.run_required(fn _, _, _ ->
          File.write!("mix.exs", "# changed")
          {"", 0}
        end)
      end
    end)
  end
end
