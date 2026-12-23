defmodule Plumbline.LadderTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: Report
  alias Mix.Tasks.Plumbline.Ci
  alias Mix.Tasks.Plumbline.Climb
  alias Mix.Tasks.Plumbline.Lock
  alias Plumbline.API
  alias Plumbline.Contract.Spec
  alias Plumbline.Evidence
  alias Plumbline.EvidenceHelper
  alias Plumbline.Ladder
  alias Plumbline.Plan
  alias Plumbline.Runner
  alias Plumbline.Standards

  @moduletag :tmp_dir
  @lock "test/plumbline/standard.lock"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    File.touch!(".formatter.exs")
    File.touch!("mix.lock")
    File.mkdir_p!("test/plumbline")
    on_exit(fn -> File.cd!(previous) end)
    :ok
  end

  test "failure IDs and lock decisions survive different repair guidance" do
    plan = Plan.current()
    rows = EvidenceHelper.results(plan, ["compile"], 97.0)
    lock = %{through: :build, floor: nil}
    contracts = API.contracts(nil)

    verdict = fn findings ->
      results =
        Enum.map(rows, fn
          %{id: "compile"} = row -> %{row | findings: findings}
          row -> row
        end)

      report = Ladder.evaluate(plan, {:measured, results}, lock, contracts)
      assert report.measured == nil
      assert report.failures == ["compile", "standard.lock"]
      assert report.advisories == []
      report.next
    end

    default = verdict.([])
    specific = verdict.([%{"message" => "Warning", "repair" => "Fix the warning."}])
    assert specific =~ "Fix the warning."
    refute specific == default
  end

  test "stale results retain API drift but cannot count past failures or passes" do
    plan = Plan.current()
    rows = EvidenceHelper.results(plan, ["compile"], 97.0)
    lock = %{through: :build, floor: nil, api: String.duplicate("A", 64)}
    report = Ladder.evaluate(plan, {:stale, rows}, lock, API.contracts(lock.api))
    assert report.measured == nil
    assert report.failures == ["api.lock"]
    assert report.observations == %{}
    assert report.api.result == :unverified
    assert {:error, _} = Plumbline.Lock.propose(report, true)
  end

  test "a report keeps the executable plan and its policy settings" do
    for {settings, level} <- [
          {"[]", :type_checked},
          {"[xref: [max_cycles: 1]]", nil},
          {"[credo: [strict: false]]", :build},
          {"[coverage: [threshold: 99]]", :readable}
        ] do
      File.write!(".plumbline.exs", settings)
      plan = Plan.current()
      observations = {:measured, EvidenceHelper.results(plan, [], 96.0)}
      contracts = API.contracts(nil)
      lock = %{through: :tested, floor: 95}
      report = Ladder.evaluate(plan, observations, lock, contracts)
      assert report.measured == level
      assert Ladder.evaluate(report.plan, observations, lock, contracts) == report
      assert Plan.executions(report.plan) == Plan.executions(plan)
    end
  end

  test "identical assessment inputs give the same result when contract files change" do
    plan = Plan.current()
    measurement = {:measured, EvidenceHelper.results(plan, [], 95.0)}
    no_files = API.contracts(nil)
    empty = Ladder.evaluate(plan, measurement, nil, no_files)
    File.mkdir_p!("test/plumbline")
    path = "test/plumbline/demo_test.exs"
    File.write!(path, "use Plumbline.APICase")
    assert Plumbline.Runner.report().api.count == 1
    assert Ladder.evaluate(plan, measurement, nil, no_files) == empty

    active = Plan.current()
    lock = %{through: :build, floor: nil, api: API.contracts(nil).digest}
    contracts = API.contracts(lock.api)
    active_rows = {:measured, EvidenceHelper.results(active, [], 95.0)}
    report = Ladder.evaluate(active, active_rows, lock, contracts)
    assert %{api: %{status: :protected, result: :passed}, failures: []} = report

    missing = {:measured, Enum.reject(elem(active_rows, 1), &(&1.id == "api"))}
    incomplete = Ladder.evaluate(active, missing, lock, contracts)
    assert incomplete.api.result == :unverified
    assert incomplete.failures == ["api"]
    assert %{status: :unverified} = Enum.find(incomplete.practices, &(&1.step == "api"))

    File.rm!(path)
    assert Ladder.evaluate(active, active_rows, lock, contracts) == report

    assert Ladder.evaluate(active, active_rows, lock, API.contracts(lock.api)).failures == [
             "api.lock"
           ]

    assert EvidenceHelper.assess(active, [], 95.0, lock).failures == ["api.lock"]
  end

  test "a standalone plugin that runs Credo cannot become advisory or lower Readable" do
    command = ~w(credo --config-file team.exs)

    plan = [
      {TeamChecks, "dependency team", Spec.command({command, "team rules"})}
      | Plan.current()
    ]

    status = fn args -> if args == command, do: 1, else: 0 end

    for protected <- [nil, :build] do
      if protected, do: File.write!(@lock, "plumbline 1\nthrough build\n")

      capture_io(fn ->
        report = Runner.run(plan, fn "mix", args, _ -> {"| 96.00% | Total |", status.(args)} end)
        assert report.failures == ["TeamChecks"]
        assert report.measured == :type_checked
        assert report.advisories == []
        assert report.next =~ "TeamChecks"
        assert {:error, _} = Plumbline.Lock.candidate(report)
      end)

      assert {:measured, rows} = Evidence.read(plan)
      assert Enum.map(Enum.reject(rows, &(&1.exit_code == 0)), & &1.id) == ["TeamChecks"]
      assert Enum.find(rows, &(&1.id == "coverage")).metrics == %{"line_percent" => 96.0}
    end
  end

  test "a second run cannot replace the first run's coverage before assessment" do
    File.write!(@lock, "plumbline 1\nthrough tested\ncoverage 95\n")
    plan = Plan.current()

    capture_io(fn ->
      first =
        Runner.run(plan, fn
          "mix", ["plumbline.coverage", _], _ ->
            {"| 91.00% | Total |", 0}

          "mix", ["dialyzer" | _], _ ->
            second = Runner.run(plan, fn _, _, _ -> {"| 99.00% | Total |", 0} end)
            assert second.coverage == 99.0
            assert Plumbline.Runner.report().coverage == 99.0
            assert second.failures == []
            {"", 0}

          "mix", _, _ ->
            {"", 0}
        end)

      refute File.exists?("cover/plumbline.txt")
      assert first.coverage == 91.0
      assert first.failures == ["standard.lock"]
      assert first == Plumbline.Runner.report()
      assert capture_io(fn -> Report.run(["--report"]) end) =~ "last CI 91.00%"
      assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    end)
  end

  test "missing and malformed totals cannot reuse a previous measurement" do
    plan = Plan.current()

    for output <- [
          "",
          "| 101.00% | Total |",
          "| 96% | Total |\n| 9.9.3% | Total |",
          "| 96% | Total |\n|  | Total |"
        ] do
      File.mkdir_p!("cover")
      File.write!("cover/plumbline.txt", "100%")

      capture_io(:stderr, fn ->
        capture_io(fn ->
          result = Runner.run(plan, fn _, _, _ -> {output, 0} end)
          assert result.failures == ["coverage"]
          assert result.measured == :readable
          assert result.coverage == nil
          assert File.read!("cover/plumbline.txt") == "100%"
          assert result == Plumbline.Runner.report()
        end)
      end)
    end
  end

  test "CI, report, climb and lock share one plan and matching results" do
    assert %{measured: nil, state: :unmeasured} = Plumbline.Runner.report()
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "mix plumbline.ci"
    initial = capture_io(fn -> Report.run(["--report"]) end)
    assert initial =~ ~r/Build +unverified/
    assert initial =~ ~r/Type checked +unverified/
    refute File.exists?("cover")

    capture_io(fn ->
      assert %{measured: :type_checked, failures: [], coverage: 93.37} =
               Runner.run(Plan.current(), fn "mix", _, _ -> {"| 93.37% | Total |", 0} end)
    end)

    assert %{state: :measured, measured: :type_checked, floor: nil} = Plumbline.Runner.report()
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "Measured   Type checked"
    assert capture_io(fn -> Climb.run([]) end) =~ "mix plumbline.lock"
    assert capture_io(fn -> Lock.run([]) end) =~ "coverage 93"
    refute File.exists?(@lock)
    capture_io(fn -> Lock.run(["--write"]) end)
    proposal = File.read!(@lock)
    assert "plumbline 2\nthrough type_checked\ncoverage 93\ncheck " <> _ = proposal
    assert %{state: :measured, floor: 93} = Plumbline.Runner.report()
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Protected  Type checked"
    assert capture_io(fn -> Lock.run([]) end) =~ "Already protected"

    record([], 92.99)
    assert %{measured: :readable, failures: ["standard.lock"]} = Plumbline.Runner.report()
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "92.99% to at least 93%"
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "Raise coverage"
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    assert File.read!(@lock) == proposal

    record([], 95.3)

    assert {:ok, "plumbline 2\nthrough type_checked\ncoverage 95\ncheck " <> _} =
             Plumbline.Lock.propose(Plumbline.Runner.report(), true)
  end

  test "unmeasured, edited and corrupt evidence cannot promote the package" do
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    record([], 92.4)
    File.mkdir_p!("lib")
    File.write!("lib/sample.ex", "defmodule Sample do\nend\n")
    assert %{state: :stale, measured: nil} = Plumbline.Runner.report()
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    record([], 93.0)
    File.write!(".plumbline.exs", "[dialyzer: false]")
    assert Plumbline.Runner.report().state == :stale
    File.write!("cover/plumbline-run.json", "bad data")
    assert Plumbline.Runner.report().state == :unmeasured
  end

  test "each measured standard can keep the same API while later checks still fail" do
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/demo_test.exs", "use Plumbline.APICase")
    assert %{api: %{status: :unprotected, result: :unverified}} = Plumbline.Runner.report()
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    record(["format"], 94.9)
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    record(~w(credo coverage doctor dialyzer), 61.0)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Readable"
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "Available  Build + API"

    assert {:ok, "plumbline 2\nthrough build\napi " <> rest = first} =
             Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    [digest, checks] = String.split(rest, "\n", parts: 2)
    assert digest =~ ~r/\A[A-F0-9]{64}\z/
    assert checks =~ "check api "
    File.write!(@lock, first)

    for {through, failures, pct} <- [
          {:readable, ~w(coverage doctor dialyzer), 61.0},
          {:tested, ~w(doctor dialyzer), 94.9},
          {:documented, ["dialyzer"], 94.9},
          {:type_checked, [], 94.9}
        ] do
      record(failures, pct)

      assert %{
               api: %{status: :protected},
               measured: ^through,
               failures: [],
               advisories: ^failures
             } =
               Plumbline.Runner.report()

      assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
               "Measured   #{Standards.title(through)}"

      assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "mix plumbline.lock"

      assert {:ok, lock} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
      floor = if Standards.includes?(through, "coverage"), do: "coverage 94\n", else: ""

      assert String.starts_with?(
               lock,
               "plumbline 2\nthrough #{through}\n#{floor}api #{digest}\ncheck "
             )

      File.write!(@lock, lock)
    end
  end

  test "a maintainer can propose one step without accepting every measured standard" do
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/demo_test.exs", "use Plumbline.APICase")
    record([], 94.9)
    assert capture_io(fn -> Lock.run(["--through", "build"]) end) =~ "through build"
    refute File.exists?(@lock)
    capture_io(fn -> Lock.run(["--write", "--through", "build"]) end)
    first = File.read!(@lock)
    assert first =~ "through build\napi "

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "Available  Type checked + API · 94% coverage · mix plumbline.lock"

    assert capture_io(fn -> Lock.run(["--through", "readable"]) end) =~ "through readable"
    assert File.read!(@lock) == first
    capture_io(fn -> Lock.run(["--through", "readable", "--write"]) end)
    second = File.read!(@lock)
    assert second =~ "through readable\napi "
    assert second =~ "check credo "
    assert String.split(first, "\n") -- String.split(second, "\n") == ["through build"]

    assert_raise Mix.Error, ~r/protected Readable/, fn ->
      Lock.run(["--through", "build", "--write"])
    end

    record(["doctor"], 94.9)

    assert_raise Mix.Error, ~r/measured Tested/, fn ->
      Lock.run(["--through", "documented", "--write"])
    end

    assert capture_io(fn -> Lock.run(["--through", "tested"]) end) =~ "coverage 94"

    File.touch!(".doctor.exs")

    assert_raise Mix.Error, ~r/Run mix plumbline.ci/, fn ->
      Lock.run(["--through", "tested", "--write"])
    end

    assert File.read!(@lock) == second
  end

  test "CI requires execution of the approved API check even with a matching digest" do
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/demo_test.exs", "use Plumbline.APICase")
    digest = Plumbline.Runner.report().api.digest
    File.write!(@lock, "plumbline 1\nthrough build\napi #{digest}\n")
    assert Plumbline.Runner.report().failures == []
    plan = List.keydelete(Plan.current(), :api, 0)

    capture_io(fn ->
      error =
        assert_raise Mix.Error, fn ->
          Ci.run_plan(plan, fn _, _, _ -> {"| 98.00% | Total |", 0} end)
        end

      assert error.message =~ "protected API check did not run"
    end)
  end

  test "each standard has a unique name and each CI check has one owner" do
    standards = Standards.ordered()
    names = Enum.map(standards, & &1.id)
    tasks = for entry <- standards, {_, task, _} <- entry.checks, do: task
    assert names == Enum.uniq(names)
    assert tasks == Enum.uniq(tasks)

    for standard <- standards do
      assert standard.checks != []
      assert Standards.resolve(to_string(standard.id)) == standard.id
    end

    plugins = Enum.map(Plan.current(), &elem(&1, 0))
    assert Enum.take(plugins, length(Standards.keys())) == Standards.keys()

    refute Standards.owner("api")
  end

  test "only higher ladder checks are advisory after approval" do
    plan = Plan.current()

    standards = Standards.ordered()

    for %{id: protected} <- standards do
      floor = if Standards.includes?(protected, "coverage"), do: 90
      lock = %{through: protected, floor: floor}
      required = Enum.take_while(standards, &(&1.id != protected)) |> Enum.map(& &1.id)

      for {%{id: id, checks: checks}, previous} <-
            Enum.zip(standards, [nil | Enum.map(standards, & &1.id)]),
          {_, name, _} <- checks do
        report = EvidenceHelper.assess(plan, [name], 97.0, lock)
        assert report.measured == previous

        if id in [protected | required] do
          assert name in report.failures
          assert report.advisories == []
        else
          assert report.failures == []
          assert report.advisories == [name]
        end
      end
    end

    File.write!(@lock, "plumbline 1\nthrough build\n")
    File.write!(".plumbline.exs", "[plugins: [Plumbline.EvidenceHelper.Custom]]")
    record(["Plumbline.EvidenceHelper.Custom", "credo"], 95.0)

    assert %{
             measured: :build,
             failures: ["Plumbline.EvidenceHelper.Custom"],
             advisories: ["credo"]
           } =
             Plumbline.Runner.report()

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "Plumbline.EvidenceHelper.Custom"

    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
  end

  test "approval changes the decision on the same evidence without rerunning checks" do
    record(~w(credo doctor coverage), 50.0)
    assert %{failures: ~w(credo doctor coverage), advisories: []} = Plumbline.Runner.report()
    before = File.read!("cover/plumbline-run.json")
    File.write!(@lock, "plumbline 1\nthrough build\n")

    assert %{measured: :build, failures: [], advisories: ~w(credo doctor coverage)} =
             Plumbline.Runner.report()

    report = capture_io(fn -> Report.run(["--report"]) end)
    assert report =~ "CI         PASS · Build required"
    assert report =~ "Advisory   credo, doctor, coverage"
    assert report =~ "Next       Readable"
    assert report =~ ~r/on +credo +strict .*advisory/
    assert report =~ ~r/on +compile +no compiler warnings .*required/
    refute report =~ "Failed"
    File.write!(@lock, "plumbline 1\nthrough readable\n")

    assert %{failures: ["credo", "standard.lock"], advisories: ["doctor", "coverage"]} =
             Plumbline.Runner.report()

    assert File.read!("cover/plumbline-run.json") == before
  end

  test "an existing Build lock can gain API protection with coverage disabled" do
    File.write!(".plumbline.exs", "[coverage: false, credo: false]")
    File.write!(@lock, "plumbline 1\nthrough build\n")
    File.mkdir_p!("test/plumbline")
    path = "test/plumbline/demo_test.exs"
    File.write!(path, "use Plumbline.APICase")
    record([], nil)

    assert {:ok, "plumbline 2\nthrough build\napi " <> _ = lock} =
             Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    File.write!(@lock, lock)
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "API tests  1 · protected · passed"

    record(["api"], nil)

    assert %{measured: :build, failures: ["api"], api: %{result: :failed}} =
             Plumbline.Runner.report()

    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    File.write!(path, "use Plumbline.APICase\n@moduletag :skip")

    assert %{state: :stale, api: %{status: :changed, result: :unverified}} =
             Plumbline.Runner.report()

    File.rm!(path)
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "API tests  0 · changed"

    capture_io(fn ->
      error =
        assert_raise Mix.Error, fn ->
          Ci.run_plan(Plan.current(), fn _, _, _ -> {"", 0} end)
        end

      assert error.mix == 1
      assert error.message =~ "failed checks: standard.lock, api.lock"
      assert error.message =~ "Restore the approved API tests"
    end)

    assert %{measured: :build, failures: ["standard.lock", "api.lock"]} =
             Plumbline.Runner.report()

    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    assert File.read!(@lock) == lock
  end

  test "a trusted Build contract cannot be replaced during a climb" do
    digest = String.duplicate("A", 64)
    File.write!("base.lock", "plumbline 1\nthrough build\napi #{digest}\n")
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)
    File.write!(@lock, "plumbline 1\nthrough readable\napi #{digest}\n")
    assert Plumbline.Runner.report().protected == :readable
    File.write!(@lock, "plumbline 1\nthrough readable\n")
    assert_raise Mix.Error, ~r/Restore/, &Plumbline.Runner.report/0
    File.write!(@lock, "plumbline 1\nthrough build\napi invalid\n")
    assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
    File.write!(@lock, "plumbline 1\nthrough build\ncoverage 90\napi #{digest}\n")
    assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
  end

  test "standards are cumulative and extension failures block lock proposals" do
    plan = Plan.current()

    for {failed, through} <- [
          {"format", nil},
          {"deps.unlock", nil},
          {"xref", nil},
          {"compile", nil},
          {"plumbline_credo", :build},
          {"credo", :build},
          {"coverage", :readable},
          {"doctor", :tested},
          {"dialyzer", :documented}
        ] do
      report = EvidenceHelper.assess(plan, [failed], 96.0)
      assert report.measured == through
      assert report.next =~ failed
    end

    File.write!(".plumbline.exs", "[plugins: [Plumbline.EvidenceHelper.Custom]]")
    record(["Plumbline.EvidenceHelper.Custom"], 97.0)

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "Plumbline.EvidenceHelper.Custom"

    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    record(["coverage"], nil)
    assert Plumbline.Runner.report().measured == :readable
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "checks passed · reach Tested first"
  end

  test "a protected package cannot skip a core check" do
    File.write!(@lock, "plumbline 1\nthrough type_checked\ncoverage 93\n")
    File.write!(".plumbline.exs", "[coverage: false, dialyzer: false]")

    capture_io(fn ->
      error =
        assert_raise Mix.Error, ~r/failed checks: standard\.lock/, fn ->
          Ci.run_plan(Plan.current(), fn _, _, _ -> {"", 0} end)
        end

      assert error.message =~ "Protected Type checked, measured Readable."
      assert error.message =~ "Tested · Enable coverage."
      assert error.message =~ "Type checked · Enable dialyzer."
    end)

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Enable coverage"
  end

  test "custom policy is reported separately from the default standard" do
    File.touch!(".doctor.exs")
    record([], 95.0)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Doctor"
    File.write!(".plumbline.exs", "[credo: [strict: false]]")
    record([], 95.0)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "strict Credo"
  end

  test "CI rejects missing or weakened locks against a trusted baseline" do
    File.write!("base.lock", "plumbline 1\nthrough type_checked\ncoverage 95\n")
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)
    assert_raise Mix.Error, ~r/Restore/, &Plumbline.Runner.report/0
    File.write!(@lock, "plumbline 1\nthrough type_checked\ncoverage 94\n")
    assert_raise Mix.Error, ~r/Restore/, &Plumbline.Runner.report/0
    File.write!(@lock, "plumbline 1\nthrough type_checked\ncoverage 96\n")
    assert Plumbline.Runner.report().floor == 96
    File.write!(@lock, "bad data")
    assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
  end

  test "protects reviewed API tests without locking unrelated tests" do
    File.mkdir_p!("test/plumbline/example")
    path = "test/plumbline/example/model_test.exs"
    File.write!(path, "use Plumbline.APICase, async: true\n")
    File.write!(@lock, "plumbline 1\nthrough type_checked\ncoverage 94\n")
    record([], 94.2)

    assert capture_io(fn -> Report.run(["--report"]) end) =~ "API tests  1 · unprotected"

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "Available  Type checked + API · 94% coverage"

    assert {:ok, lock} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    assert lock =~ ~r/coverage 94\napi [0-9A-F]{64}\n/
    File.write!(@lock, lock)
    File.write!("test/plumbline/other_test.exs", "use ExUnit.Case")
    record([], 95.1)
    assert Plumbline.Runner.report().api.status == :protected
    assert {:ok, proposal} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    assert proposal == String.replace(lock, "coverage 94", "coverage 95")

    File.write!(path, "use Plumbline.APICase\n@moduletag :skip\n")
    record([], 99.0)

    assert %{measured: :type_checked, api: %{status: :changed}, failures: ["api.lock"]} =
             Plumbline.Runner.report()

    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    File.rm!(path)

    capture_io(fn ->
      error =
        assert_raise Mix.Error, fn ->
          Ci.run_plan(Plan.current(), fn _, _, _ -> {"| 98.00% | Total |", 0} end)
        end

      assert error.message =~ "Restore the approved API tests"
    end)

    assert %{count: 0, digest: nil, status: :changed} = Plumbline.Runner.report().api
  end

  test "trusted API digest cannot be removed or replaced by a higher coverage floor" do
    base = "plumbline 1\nthrough tested\ncoverage 90\napi " <> String.duplicate("A", 64) <> "\n"
    File.write!("base.lock", base)
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")
    on_exit(fn -> System.delete_env("PLUMBLINE_BASE_LOCK") end)

    stronger = "plumbline 1\nthrough type_checked\ncoverage 99\n"
    File.write!(@lock, stronger)
    assert_raise Mix.Error, ~r/Restore/, &Plumbline.Runner.report/0
    File.write!(@lock, stronger <> "api " <> String.duplicate("B", 64))
    assert_raise Mix.Error, ~r/Restore/, &Plumbline.Runner.report/0
    File.write!(@lock, stronger <> "api invalid")
    assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
  end

  test "the report, lock and proposals use names from a single ordered catalogue" do
    record([], 95.0)
    report = Plumbline.Runner.report()

    assert Enum.map(report.standards, &elem(&1, 0)) == [
             :build,
             :readable,
             :tested,
             :documented,
             :type_checked
           ]

    assert report.protected == nil
    assert report.measured == :type_checked

    assert {:ok, "plumbline 2\nthrough tested\ncoverage 95\ncheck " <> _} =
             Plumbline.Lock.propose(Plumbline.Runner.report(), :tested)

    assert Plumbline.Report.preview(report) == Plumbline.Report.preview(report, 5)
    assert_raise Mix.Error, fn -> Climb.run(["--limit", "0"]) end
    refute File.exists?(@lock)

    for name <- ["1", "unknown"] do
      assert_raise Mix.Error, ~r/Unknown standard/, fn -> Lock.run(["--through", name]) end
    end

    for line <- ["level 1", "through 1", "through unknown", "through tested"] do
      File.write!(@lock, "plumbline 1\n#{line}\n")
      assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
    end
  end

  test "commands reject unsupported flags" do
    assert_raise Mix.Error, ~r/Usage/, fn -> Climb.run(["--fix"]) end
    assert_raise Mix.Error, ~r/Usage/, fn -> Climb.run(["--level", "1"]) end
    assert_raise Mix.Error, ~r/Usage/, fn -> Climb.run(["--propose"]) end
  end

  test "Build and Readable apply before coverage is available" do
    File.write!(".plumbline.exs", "[coverage: false]")
    record([], nil)

    assert {:ok, "plumbline 2\nthrough readable\ncheck " <> _ = lock} =
             Plumbline.Lock.propose(Plumbline.Runner.report(), true)

    File.write!(@lock, lock)
    assert capture_io(fn -> Report.run(["--report"]) end) =~ "Protected  Readable"
    assert {:unchanged, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    File.write!(".plumbline.exs", "[xref: [max_cycles: 1]]")
    record([], 98.0)
    assert %{measured: nil, failures: ["standard.lock"]} = Plumbline.Runner.report()
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "xref"
    File.write!(".plumbline.exs", "[unused_deps: false]")
    record([], 91.0)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "unused dependency"
    File.write!(".plumbline.exs", "[dialyzer: false]")
    record([], 91.4)

    assert {:ok, "plumbline 2\nthrough documented\ncoverage 91\ncheck " <> _} =
             Plumbline.Lock.propose(Plumbline.Runner.report(), true)
  end

  test "a stronger package threshold wins over the lock" do
    File.write!(@lock, "plumbline 1\nthrough tested\ncoverage 94\n")
    File.write!(".plumbline.exs", "[coverage: [threshold: 96.5]]")
    record(["coverage"], 95.0)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "96.5%"
    File.write!(@lock, "plumbline 1\nthrough tested\ncoverage 89\n")
    assert_raise Mix.Error, ~r/Invalid/, &Plumbline.Runner.report/0
  end

  defp record(failures, pct) do
    EvidenceHelper.record(failures, pct)
  end

  test "the configured limit decides Build independently of the Xref label" do
    for {max, expected} <- [{0, :type_checked}, {1, nil}] do
      File.write!(".plumbline.exs", "[xref: [max_cycles: #{max}]]")
      plan = Plan.current()

      renamed =
        Enum.map(plan, fn
          {:xref, reason, spec} -> {:xref, reason, %{spec | description: spec.description <> "."}}
          entry -> entry
        end)

      assert EvidenceHelper.assess(plan, [], 98.0).measured == expected
      assert EvidenceHelper.assess(renamed, [], 98.0).measured == expected
    end
  end
end
