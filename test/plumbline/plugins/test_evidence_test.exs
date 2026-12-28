defmodule Plumbline.Plugins.TestEvidenceTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO
  alias Plumbline.{Assessment, Config, Project, Recommendation}
  alias Plumbline.Plugins.Mix.Test
  alias Plumbline.Plugins.Mix.Test.Events
  alias Plumbline.Plugins.TestEvidence
  alias Plumbline.Plugins.TestEvidence.Isolation

  @options [isolation: true, reliability: [seeds: [17, 41, 83]]]
  @file_path "test/example_test.exs"

  defp row(status), do: Map.put(TestHelper.row(status), :parameters, nil)

  defp observation(count, changed) do
    row(:passed)
    |> Map.take([:file, :line, :name, :module, :parameters])
    |> Map.merge(%{children: count, env_changed: changed})
  end

  defp normal(rows) do
    cases = [row(:passed), %{row(:passed) | name: "test unwatched"}]
    output = TestHelper.encode(cases) <> "\nPLUMBLINE_ISOLATION " <> JSON.encode!(rows)
    {output <> "\nPLUMBLINE_LINES 99 100", 0}
  end

  defp seeded(seed, status, overrides \\ %{}) do
    test = Map.merge(row(status), overrides)
    text = "private log\nPLUMBLINE_SEED #{seed}\n" <> TestHelper.encode([test])
    {text, if(status == :failed, do: 2, else: 0)}
  end

  defp execute("mix", ["test", "--seed", seed, "--formatter", formatter], opts) do
    assert formatter == inspect(TestEvidence)
    assert opts[:env] == [{"MIX_ENV", "test"}]
    send(self(), {:run, seed})
    seeded(seed, if(seed == "41", do: :failed, else: :passed))
  end

  defp execute("mix", [task | args], opts) do
    assert inspect(Isolation) in args
    assert opts[:env] == [{"MIX_ENV", "test"}]
    send(self(), {:run, task})
    normal([observation(1, false)])
  end

  test "Jido shares one coverage run with isolation and executes exactly the requested seeds" do
    standard = Project.standard!("project", jido: [test_hygiene: true], test_evidence: @options)

    checks =
      Enum.filter(
        standard.checks,
        &(&1.fact in ~w(test coverage test_isolation test_reliability))
      )

    standard = %{standard | checks: checks}
    first = Project.assess(standard: standard, command: &execute/3)
    assert Assessment.passed?(first)
    assert first == Project.assess(standard: standard, command: &execute/3)

    for _ <- 1..2, run <- ["run", "17", "41", "83"] do
      assert_received {:run, ^run}
    end

    refute_received {:run, _}

    assert [%{actual: 99.0}, %{actual: 99.0}] =
             Enum.filter(first.results, &(&1.fact == "coverage"))

    assert [iso, rel] = Enum.filter(first.results, &(&1.status == :drift))
    assert %{watched: 1, findings: [%{"children" => 1}]} = iso.evidence

    assert %{seeds: [17, 41, 83], findings: [%{"outcomes" => ["passed", "failed", "passed"]}]} =
             rel.evidence

    refute inspect(rel.evidence) =~ "private log"
    assert [isolation, reliability] = Recommendation.gaps(first, standard, nil)
    assert isolation["next_step"] =~ "test/example_test.exs:12"
    assert reliability["next_step"] =~ "17, 41, 83"
    assert isolation["verify"] == ~w(mix plumbline --only test_isolation)
    assert reliability["verify"] == ~w(mix plumbline --only test_reliability)
  end

  test "focused selection includes only the requested runs" do
    standard = Project.standard!("project", test_evidence: @options)

    for {selector, expected} <- [
          {"test_isolation", ["test"]},
          {"test_reliability", ["17", "41", "83"]},
          {"test_evidence", ["test", "17", "41", "83"]}
        ] do
      report = Project.assess(standard: Config.focus!(standard, selector), command: &execute/3)
      assert Assessment.passed?(report)
      for run <- expected, do: assert_received({:run, ^run})
      refute_received {:run, _}
    end

    assert [%{fact: "test"}, %{fact: "test_isolation", required: false}] =
             Project.standard!("project", test_evidence: [isolation: true]).checks

    assert [%{fact: "test_reliability", required: false}] =
             Project.standard!("project", test_evidence: [reliability: [seeds: [1, 2]]]).checks
  end

  test "plain test runs do not install the isolation formatter or repeat the suite" do
    command = fn "mix", args, _ ->
      assert args == Test.command().args
      send(self(), :run)
      {TestHelper.encode([row(:passed)]), 0}
    end

    standard = Project.standard!("project", [:jido]) |> Config.focus!("test")

    assert [%{fact: "test", status: :met}] =
             Project.assess(standard: standard, command: command).results

    assert_received :run
    refute_received :run
    assert :ok = TestEvidence.watch(%{async: false}, :demo, :probe)
  end

  test "missing, duplicate, pending and unmatched cleanup records are unknown" do
    standard = Project.standard!("project", test_evidence: [isolation: true])
    clean = observation(0, false)

    for {rows, status} <- [
          {[clean], :met},
          {[], :unknown},
          {[:pending], :unknown},
          {[clean, clean], :unknown},
          {[%{clean | line: 99}], :unknown},
          {[%{clean | children: -1}], :unknown},
          {[observation(0, true)], :drift},
          {[observation(2, true)], :drift}
        ] do
      report = Project.assess(standard: standard, command: fn _, _, _ -> normal(rows) end)
      assert [_, %{status: ^status}] = report.results

      if status != :met do
        assert [gap] = Recommendation.gaps(report, standard, nil)

        assert gap["next_step"] =~
                 if(status == :unknown, do: "watch/3", else: "application setting")
      end
    end

    assert Events.clean("failure\nPLUMBLINE_ISOLATION []\n") == "failure"
  end

  test "a failed normal test blocks isolation without hiding the failure" do
    standard = Project.standard!("project", test_evidence: [isolation: true])
    command = fn _, _, _ -> {TestHelper.encode([row(:failed)]), 2} end
    report = Project.assess(standard: standard, command: command)
    refute Assessment.passed?(report)
    assert [%{status: :drift}, %{blocked_by: ["project.test"]}] = report.results
  end

  test "the reliability formatter reports the actual ExUnit seed" do
    text =
      capture_io(fn ->
        assert {:ok, state} = TestEvidence.init(seed: 52)
        assert {:noreply, ^state} = TestEvidence.handle_cast({:suite_finished, %{}}, state)
      end)

    assert text =~ "PLUMBLINE_SEED 52"
    assert {:ok, []} = Events.read(text)
  end

  test "fixed seeds require complete matching cases and valid command outcomes" do
    standard =
      Project.standard!("project",
        test_evidence: [reliability: [seeds: [0, 1], files: [@file_path]]]
      )

    [check] = standard.checks
    refute Config.local?(check)
    {passed, 0} = seeded(1, :passed)

    for {status, second} <- [
          {:met, seeded(1, :passed)},
          {:drift, seeded(1, :failed)},
          {:unknown, seeded(0, :passed)},
          {:unknown, {:error, :timeout}},
          {:unknown, {"", 1}},
          {:unknown, {passed, 1}},
          {:unknown, seeded(1, :skipped)},
          {:unknown, seeded(1, :invalid)},
          {:unknown, seeded(1, :passed, %{name: "other"})},
          {:unknown, seeded(1, :passed, %{parameters: 1})},
          {:unknown, seeded(1, :passed, %{file: "other.exs"})},
          {:unknown, {passed <> "\n" <> passed, 0}},
          {:unknown, {"PLUMBLINE_SEED 1\n" <> TestHelper.encode([]), 0}}
        ] do
      cmd = fn "mix", ["test", "--seed", seed, "--formatter", _, @file_path], _ ->
        if seed == "0", do: seeded(0, :passed), else: second
      end

      report = Project.assess(standard: standard, command: cmd)
      assert [%{status: ^status}] = report.results

      if status == :unknown do
        assert [gap] = Recommendation.gaps(report, standard, nil)
        assert gap["next_step"] =~ "fixed seeds"
      end
    end

    stable = fn _, ["test", "--seed", seed | _], _ -> seeded(seed, :failed) end
    assert [%{status: :met}] = Project.assess(standard: standard, command: stable).results
  end

  test "repeats require an explicit list of distinct nonnegative seeds" do
    for options <- [
          [],
          [isolation: 1],
          [reliability: true],
          [reliability: []],
          [reliability: [seeds: [1, 1]]],
          [reliability: [seeds: [1]]],
          [reliability: [seeds: [-1, 2]]],
          [reliability: [seeds: [1, 2], files: [nil]]],
          [reliability: [seeds: [1, 2], files: ["--bad.exs"]]],
          [reliability: [seeds: [1, 2], files: ["../bad.exs"]]]
        ] do
      assert_raise ArgumentError, fn -> TestEvidence.checks(options) end
    end
  end
end

defmodule Plumbline.Plugins.IsolationTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Plumbline.Plugins.TestEvidence
  alias Plumbline.Plugins.TestEvidence.Isolation

  setup_all do
    {:ok, table} = Isolation.init([])
    %{table: table}
  end

  test "the formatter observes a surviving child and environment drift after cleanup", ctx do
    table = ctx.table
    assert {:noreply, ^table} = Isolation.handle_cast({:test_started, ctx}, table)

    child =
      spawn(fn ->
        receive do
          :done -> :ok
        end
      end)

    on_exit(fn ->
      send(child, :done)
      Application.delete_env(:plumbline, :isolation_probe)
      text = capture_io(fn -> Isolation.handle_cast({:suite_finished, %{}}, table) end)
      refute text =~ "private value"
      assert "PLUMBLINE_ISOLATION " <> json = String.trim(text)
      assert [%{"children" => 1, "env_changed" => true, "line" => line}] = JSON.decode!(json)
      assert line == ctx.line
    end)

    TestEvidence.watch(ctx, :plumbline, :isolation_probe)
    Application.put_env(:plumbline, :isolation_probe, "private value")
  end
end
