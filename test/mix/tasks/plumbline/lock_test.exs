defmodule Mix.Tasks.Plumbline.LockTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Lock
  alias Plumbline.EvidenceHelper

  @moduletag :tmp_dir
  @lock "test/plumbline/standard.lock"
  @build "plumbline 1\nthrough build\n"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!(".formatter.exs")
    :ok
  end

  test "preview reads saved evidence and only an explicit write creates the lock" do
    EvidenceHelper.record([], 96.24)
    evidence = File.read!("cover/plumbline-run.json")
    assert Plumbline.Lock.path() == @lock
    assert {:ok, candidate} = Plumbline.climb(propose: true)
    assert candidate == "plumbline 1\nthrough type_checked\ncoverage 96\n"

    preview = run([])
    assert preview =~ "through type_checked"
    assert preview =~ "coverage 96"
    refute File.exists?("test")
    assert run([]) == preview

    run(["--write"])
    assert File.read!(@lock) == candidate
    assert %{state: :measured, protected: :type_checked, floor: 96} = Plumbline.report()
    assert File.read!("cover/plumbline-run.json") == evidence
    refute File.exists?("cover/plumbline.lock.next")
    refute File.exists?("plumbline.lock")

    File.touch!(@lock, {{2020, 1, 1}, {0, 0, 0}})
    before = File.stat!(@lock).mtime
    assert run([]) =~ "Already protected"
    assert run(["--write"]) =~ "Already protected"
    assert File.stat!(@lock).mtime == before
    assert File.read!(@lock) == candidate
  end

  test "stale or missing measurements cannot create or update a lock" do
    assert_raise Mix.Error, ~r/Run mix plumbline.ci/, fn -> Lock.run(["--write"]) end
    refute File.exists?(@lock)
    EvidenceHelper.record([], 97.0)
    run(["--write", "--through", "build"])
    assert File.read!(@lock) == @build
    File.touch!("README.md")

    for args <- [[], ["--write"]] do
      assert_raise Mix.Error, ~r/Run mix plumbline.ci/, fn -> Lock.run(args) end
      assert File.read!(@lock) == @build
    end
  end

  test "invalid options and malformed files leave the current lock intact" do
    EvidenceHelper.record([], 95.0)
    File.mkdir_p!("test/plumbline")
    File.write!(@lock, @build)

    for args <- [
          ["--write", "--through"],
          ["--write", "--write"],
          ["--through", "build", "--through", "tested", "--write"],
          ["--write", "--force"],
          ["--write", "tested"]
        ] do
      assert_raise Mix.Error, ~r/Usage/, fn -> Lock.run(args) end
      assert File.read!(@lock) == @build
    end

    File.write!(@lock, "incomplete")
    assert_raise Mix.Error, ~r/Invalid/, fn -> Lock.run(["--write"]) end
    assert File.read!(@lock) == "incomplete"
  end

  test "a legacy root lock requires an explicit move and conflicts are never resolved silently" do
    EvidenceHelper.record([], 95.0)
    File.write!("plumbline.lock", @build)
    assert_raise Mix.Error, ~r/Move.*standard\.lock/, fn -> Lock.run(["--write"]) end
    refute File.exists?(@lock)

    File.mkdir_p!("test/plumbline")
    other = "plumbline 1\nthrough readable\n"
    File.write!(@lock, other)
    assert_raise Mix.Error, ~r/Found both/, &Plumbline.report/0
    assert_raise Mix.Error, ~r/Found both/, fn -> Lock.run(["--write"]) end
    assert File.read!("plumbline.lock") == @build
    assert File.read!(@lock) == other
  end

  defp run(args), do: capture_io(fn -> assert :ok = Lock.run(args) end)
end
