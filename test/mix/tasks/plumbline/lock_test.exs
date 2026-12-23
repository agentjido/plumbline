defmodule Mix.Tasks.Plumbline.LockTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Ci
  alias Mix.Tasks.Plumbline.Lock
  alias Plumbline.EvidenceHelper
  alias Plumbline.Plan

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

  test "a trusted lock lists all lost protections without changing either file" do
    api = String.duplicate("A", 64)
    behavior = String.duplicate("B", 64)
    base = "plumbline 1\nthrough tested\ncoverage 94\napi #{api}\nbehavior #{behavior}\n"
    File.mkdir_p!(Path.dirname(@lock))
    File.write!("base.lock", base)
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)

    candidate = "plumbline 1\nthrough tested\ncoverage 93\nbehavior #{api}\n"
    File.write!(@lock, candidate)
    error = assert_raise Mix.Error, &Plumbline.Lock.read/0
    assert error.message =~ "Coverage floor fell from 94% to 93%"
    assert error.message =~ "Missing api contract"
    assert error.message =~ "Changed behavior contract"
    assert File.read!(@lock) == candidate
    assert File.read!("base.lock") == base

    File.write!(@lock, @build)
    error = assert_raise Mix.Error, &Plumbline.Lock.read/0
    assert error.message =~ "Standard fell from Tested to Build"
    assert error.message =~ "Missing coverage floor"
    File.rm!(@lock)
    assert_raise Mix.Error, ~r/Missing test\/plumbline\/standard.lock/, &Plumbline.Lock.read/0

    File.write!(@lock, String.replace(base, "coverage 94", "coverage 95"))
    assert %{floor: 95} = Plumbline.Lock.read()
  end

  test "preview reads saved evidence and only an explicit write creates the lock" do
    EvidenceHelper.record([], 96.24)
    evidence = File.read!("cover/plumbline-run.json")
    assert Plumbline.Lock.path() == @lock
    assert {:ok, candidate} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    assert "plumbline 2\nthrough type_checked\ncoverage 96\ncheck " <> _ = candidate

    # A previous Mix.Project.in_project/3 can leave a one-time app heading pending.
    Mix.Shell.IO.print_app()
    preview = run([])
    assert preview =~ "through type_checked"
    assert preview =~ "coverage 96"
    refute File.exists?("test")
    assert run([]) == preview

    run(["--write"])
    assert File.read!(@lock) == candidate
    assert %{state: :measured, protected: :type_checked, floor: 96} = Plumbline.Runner.report()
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
    assert "plumbline 2\nthrough build\ncheck " <> _ = build = File.read!(@lock)
    File.touch!("README.md")

    for args <- [[], ["--write"]] do
      assert_raise Mix.Error, ~r/Run mix plumbline.ci/, fn -> Lock.run(args) end
      assert File.read!(@lock) == build
    end
  end

  test "the upgrade protects standalone checks immediately and higher steps only on approval" do
    File.mkdir_p!("test/plumbline")
    File.write!(@lock, @build)
    File.write!(".plumbline.exs", "[performance: true, reach: true]")
    EvidenceHelper.record([], 93.0)
    assert run(["--through", "build"]) =~ "check performance "
    assert File.read!(@lock) == @build
    run(["--through", "build", "--write"])
    build = File.read!(@lock)
    assert build =~ "check reach.check "
    refute build =~ "check credo "

    File.write!(".plumbline.exs", "[performance: false, reach: false, credo: false]")
    lost = ["Missing check performance", "Missing check reach.check"]
    assert %{state: :stale, policy_changes: ^lost} = Plumbline.Runner.report()
    EvidenceHelper.record([], 93.0)
    assert %{failures: ["standard.lock"], policy_changes: ^lost} = Plumbline.Runner.report()
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Missing check performance"
    assert_raise Mix.Error, ~r/Missing check reach.check/, fn -> run(["--write"]) end
    assert File.read!(@lock) == build

    capture_io(fn ->
      assert_raise Mix.Error, ~r/Missing check performance/, fn ->
        Ci.run_plan(Plan.current(), fn _, _, _ -> {"| 93% | Total |", 0} end)
      end
    end)
  end

  test "a higher step preserves approved settings and cannot remove or replace their hashes" do
    File.write!(".plumbline.exs", "[performance: true]")
    EvidenceHelper.record([], 95.0)
    run(["--through", "build", "--write"])
    File.cp!(@lock, "base.lock")
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)
    run(["--through", "readable", "--write"])
    assert Plumbline.Runner.report().failures == []
    readable = File.read!(@lock)

    File.write!(
      ".plumbline.exs",
      "[performance: true, plumbline_credo: [packages: [ex_slop: false]]]"
    )

    assert Plumbline.Runner.report().policy_changes == ["Changed check plumbline_credo"]

    new = String.duplicate("0", 64)

    for replacement <- ["", "check performance #{new}\n"] do
      File.write!(@lock, String.replace(readable, ~r/^check performance .+\n/m, replacement))
      assert_raise Mix.Error, ~r/check performance/, &Plumbline.Runner.report/0
    end

    File.write!(@lock, @build)
    assert_raise Mix.Error, ~r/Restore the approved/, &Plumbline.Runner.report/0
  end

  test "changing a tool's rules changes policy while adding source files does not" do
    File.write!(".plumbline.exs", "[reach: true]")
    File.write!(".formatter.exs", ~s([inputs: ["lib/*.ex"]]))
    EvidenceHelper.record([], 95.0)
    run(["--through", "readable", "--write"])
    File.mkdir_p!("lib")
    File.touch!("lib/new.ex")
    assert Plumbline.Runner.report().policy_changes == []
    File.write!(".formatter.exs", "[]")
    File.write!(".credo.exs", "raise :unexpected")
    File.write!(".reach.exs", "[deps: [forbidden: []]]")

    assert Plumbline.Runner.report().policy_changes == [
             "Changed check credo",
             "Changed check format",
             "Changed check reach.check"
           ]
  end

  test "Covenant declarations and proof files stay visible even with passing results" do
    File.mkdir_p!("test/contracts/proofs")
    declaration = "test/contracts/app.obligations.md"
    proof = "test/contracts/proofs/lookup case_test.exs"

    File.write!(
      declaration,
      "---\nmodules:\n  - App\n---\n### app.I1\n- **must:** Reject aliases.\n"
    )

    File.write!(proof, "assert :not_found = App.lookup(:alias)")
    File.write!(".plumbline.exs", "[obligations: true]")
    EvidenceHelper.record([], 96.0)
    run(["--write"])
    approved = File.read!(@lock)
    assert approved =~ "obligation app.I1\n"
    assert approved =~ "contract test/contracts/app.obligations.md "
    assert approved =~ "contract test/contracts/proofs/lookup%20case_test.exs "

    File.write!(proof, "assert true")
    EvidenceHelper.record([], 96.0)
    report = Plumbline.Runner.report()
    assert report.failures == ["standard.lock"]

    assert report.policy_changes == [
             "Changed contract test/contracts/proofs/lookup%20case_test.exs"
           ]

    assert Plumbline.Report.agent(report).policy_changes == report.policy_changes
    File.rm!(declaration)
    assert "Missing obligation app.I1" in Plumbline.Runner.report().policy_changes
    assert "Missing contract #{declaration}" in Plumbline.Runner.report().policy_changes
  end

  test "missing, malformed and duplicate policy rows fail closed" do
    File.mkdir_p!("test/plumbline")
    row = "check compile #{String.duplicate("A", 64)}\n"

    for rows <- ["", "check a bad\n", row <> row, row <> "obligation\n"] do
      File.write!(@lock, "plumbline 2\nthrough build\n" <> rows)
      assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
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
    assert_raise Mix.Error, ~r/Found both/, &Plumbline.Runner.report/0
    assert_raise Mix.Error, ~r/Found both/, fn -> Lock.run(["--write"]) end
    assert File.read!("plumbline.lock") == @build
    assert File.read!(@lock) == other
  end

  defp run(args), do: capture_io(fn -> assert :ok = Lock.run(args) end)
end
