defmodule Plumbline.BehaviorLockTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: ReportTask
  alias Mix.Tasks.Plumbline.Ci
  alias Plumbline.API
  alias Plumbline.Behavior
  alias Plumbline.Evidence
  alias Plumbline.EvidenceHelper
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Plan

  @moduletag :tmp_dir
  @lock "test/plumbline/standard.lock"
  @standard "test/plumbline/standard.exs"
  @case_file "test/plumbline/behavior/lookup_test.exs"
  @build "plumbline 1\nthrough build\n"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!(".formatter.exs")
    File.mkdir_p!("test/plumbline/behavior")

    File.write!(@standard, """
    [%Plumbline.Standard.Requirement{
      id: "lookup.I1", boundary: "Map.get/2", must: "Return nil for an absent key.",
      cases: %{"empty" => "No entries."}
    }]
    """)

    File.write!(@case_file, """
    defmodule LookupTest do
      use ExUnit.Case
      @tag obligation: "lookup.I1", scenario: "empty"
      test "absent key", do: assert(is_nil(Map.get(%{}, :unknown)))
    end
    """)
  end

  test "passing obligations can add protection at the same standard without an API lock" do
    record(["obligations"], 95.0)
    assert %{failures: ["obligations"], behavior: %{result: :failed}} = Plumbline.Runner.report()
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    File.write!(@lock, @build)
    record([], 95.0)

    assert %{count: 2, status: :unprotected, result: :passed, digest: digest} =
             Plumbline.Runner.report().behavior

    assert {:ok, text} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    assert String.starts_with?(text, "plumbline 2\nthrough build\nbehavior #{digest}\ncheck ")
    assert text =~ "obligation lookup.I1\n"
    assert File.read!(@lock) == @build
    File.write!(@lock, text)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Protected  Build + Behavior"

    assert capture_io(fn -> ReportTask.run(["--report"]) end) =~
             "Behavior   2 files · protected · passed"

    agent = capture_io(fn -> ReportTask.run(["--report", "--agent"]) end)
    assert %{"behavior" => %{"status" => "protected", "digest" => ^digest}} = JSON.decode!(agent)

    assert {:unchanged, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)

    record(["obligations"], 95.0)
    assert %{failures: ["obligations"], advisories: []} = Plumbline.Runner.report()
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
  end

  test "shared fixture changes invalidate behavior protection without adding tests" do
    dir = "test/plumbline/fixtures"
    File.mkdir_p!(dir)
    fixture = Path.join(dir, "lookup.json")
    File.write!(fixture, "{}")
    assert %{count: 3, digest: digest} = Behavior.contracts(nil)
    File.write!(@lock, @build <> "behavior #{digest}\n")
    assert %{status: :protected} = Behavior.contracts(digest)
    assert {[_], [@case_file], []} = Behavior.load()
    File.write!(fixture, "[]")
    assert %{failures: ["behavior.lock"]} = Plumbline.Runner.report()
  end

  test "coverage, API and behavior are protected independently" do
    File.write!("test/plumbline/demo_test.exs", "use Plumbline.APICase")
    record([], 95.0)
    assert {:ok, text} = Plumbline.Lock.propose(Plumbline.Runner.report(), :tested)
    assert text =~ ~r/coverage 95\napi [0-9A-F]{64}\nbehavior [0-9A-F]{64}\ncheck /
    File.write!(@lock, text)
    File.touch!("test/plumbline/unrelated_test.exs")
    record([], 96.0)

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "Protected  Tested + API + Behavior · 95% coverage"

    assert {:ok, stronger} = Plumbline.Lock.propose(Plumbline.Runner.report(), :tested)
    assert stronger == String.replace(text, "coverage 95", "coverage 96")

    File.write!(@case_file, "# weaker check")

    assert %{state: :stale, failures: ["behavior.lock"], api: %{status: :protected}} =
             Plumbline.Runner.report()

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "request maintainer review"
    record([], 99.0)
    assert %{failures: ["behavior.lock"]} = Plumbline.Runner.report()
    assert {:error, reason} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    assert reason =~ "maintainer review"
    assert File.read!(@lock) == text
  end

  test "the accepted digest requires a measured obligations result" do
    digest = Behavior.contracts(nil).digest
    File.write!(@lock, @build <> "behavior #{digest}\n")
    plan = Plan.current()
    rows = EvidenceHelper.results(plan, [], 95.0)
    incomplete = Enum.reject(rows, &(&1.id == "obligations"))
    lock = Lock.read()
    behavior = Behavior.contracts(digest)
    report = Ladder.evaluate(plan, {:measured, incomplete}, lock, API.contracts(nil), behavior)
    assert report.failures == ["obligations"]
    assert report.behavior.result == :unverified
    assert {:error, _} = Lock.candidate(report)

    disabled = List.keydelete(plan, :obligations, 0)
    assert_ci_failure(disabled, "Restore the obligations check")
    File.rm!(@standard)
    File.rm!(@case_file)
    assert_ci_failure(Plan.current(), "Restore the approved behavior files")
    assert %{count: 0, status: :changed} = Plumbline.Runner.report().behavior

    assert report ==
             Ladder.evaluate(plan, {:measured, incomplete}, lock, API.contracts(nil), behavior)
  end

  test "a stronger standard cannot remove or replace the trusted behavior digest" do
    digest = Behavior.contracts(nil).digest
    File.write!("base.lock", @build <> "behavior #{digest}\n")
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)
    higher = "plumbline 1\nthrough readable\n"
    File.write!(@lock, higher <> "behavior #{digest}\n")
    assert %{through: :readable, behavior: ^digest} = Lock.read()

    for line <- ["", "behavior #{String.duplicate("B", 64)}\n"] do
      File.write!(@lock, higher <> line)
      assert_raise Mix.Error, ~r/Restore the approved/, &Lock.read/0
    end
  end

  test "invalid, duplicate and out-of-order behavior digests fail closed" do
    line = "behavior #{String.duplicate("A", 64)}\n"

    for body <- ["behavior bad\n", line <> line, line <> "api #{String.duplicate("B", 64)}\n"] do
      File.write!(@lock, @build <> body)
      assert_raise Mix.Error, ~r/Invalid/, &Lock.read/0
    end
  end

  defp record(failures, percent) do
    plan = Plan.current()

    proof = %{
      "id" => "lookup.I1/empty",
      "obligation" => "lookup.I1",
      "scenario" => "empty",
      "feature" => "Return nil for an absent key.",
      "boundary" => "Map.get/2",
      "file" => @case_file,
      "line" => 4,
      "status" => if("obligations" in failures, do: "fail", else: "pass")
    }

    rows =
      Enum.map(EvidenceHelper.results(plan, failures, percent), fn
        %{id: "obligations"} = item -> Map.put(item, :cases, [proof])
        item -> item
      end)

    Evidence.save(Evidence.fingerprint(plan), rows)
  end

  defp assert_ci_failure(plan, message) do
    command = fn _, _, _ -> {"| 95.00% | Total |", 0} end

    capture_io(fn ->
      error = assert_raise Mix.Error, fn -> Ci.run_plan(plan, command) end
      assert error.message =~ message
    end)
  end
end
