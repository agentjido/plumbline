defmodule Plumbline.Plugins.TestEvidenceTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline.Capture, as: TaskCLI
  alias Plumbline.{Assessment, Config, Project, Recommendation}
  alias Plumbline.Plugins.Mix.Test.Events
  alias Plumbline.Plugins.TestEvidence
  alias Plumbline.Plugins.TestEvidence.Capture

  @moduletag :tmp_dir
  @file_path "test/example_test.exs"
  @selection [files: [@file_path]]

  defp project(dir, fun) do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule TestEvidenceFixture.MixProject do
      use Mix.Project
      def project, do: [app: :example, version: "0.1.0"]
    end
    """)

    Mix.Project.in_project(:example, dir, [build_path: Path.join(dir, "build")], fn _ ->
      File.write!(".plumbline.exs", inspect(test_evidence: @selection))
      File.mkdir_p!("test")
      File.write!(@file_path, "# test fixture")
      fun.(Config.load!())
    end)
  end

  defp output(seed, status, count, changed) do
    row = Map.put(TestHelper.row(status, %{private: "omit this tag"}), :parameters, nil)

    cleanup =
      row
      |> Map.take([:file, :line, :name, :module, :parameters])
      |> Map.merge(%{children: count, env_changed: changed})

    text =
      "omit this log\nPLUMBLINE_SEED #{seed}\nPLUMBLINE_CLEANUP #{JSON.encode!(cleanup)}\n" <>
        TestHelper.encode([row])

    {text, if(status == :failed, do: 2, else: 0)}
  end

  defp save(first, second) do
    command = fn "mix", ["test", "--seed", seed, "--formatter", formatter, @file_path], options ->
      assert formatter == inspect(Capture)
      assert options[:env] == [{"MIX_ENV", "test"}]
      send(self(), {:seed, seed})
      if seed == "17", do: first, else: second
    end

    assert capture_io(fn -> TaskCLI.capture(command) end) =~ "Saved 2 run"
    assert_received {:seed, "17"}
    assert_received {:seed, "41"}
    refute_received {:seed, _}
  end

  defp assess(standard) do
    run = fn ->
      Project.assess(standard: standard, command: fn _, _, _ -> flunk("unexpected test run") end)
    end

    report = run.()
    assert report == run.()
    assert Assessment.passed?(report)
    report
  end

  defp statuses(standard), do: Enum.map(assess(standard).results, & &1.status)

  test "the formatter reports the actual seed alongside the ExUnit suite" do
    text =
      capture_io(fn ->
        assert {:ok, state} = Capture.init(seed: 52)
        assert {:noreply, ^state} = Capture.handle_cast({:suite_finished, %{}}, state)
      end)

    assert text =~ "PLUMBLINE_SEED 52"
    assert {:ok, []} = Events.read(text)
  end

  test "cleanup observes a direct child and drift without exposing the value", ctx do
    callback = Capture.cleanup_callback(ctx, :plumbline, :isolation_probe)

    child =
      spawn(fn ->
        receive do
          :done -> :ok
        end
      end)

    on_exit(fn ->
      send(child, :done)
      Application.delete_env(:plumbline, :isolation_probe)
    end)

    Application.put_env(:plumbline, :isolation_probe, "private value")

    on_exit(fn ->
      text = capture_io(callback)
      refute text =~ "private value"
      assert "PLUMBLINE_CLEANUP " <> json = String.trim(text)
      assert %{"children" => 1, "env_changed" => true, "line" => line} = JSON.decode!(json)
      assert line == ctx.line
    end)
  end

  test "one capture supports two independent, repeatable goals and removes raw output", %{
    tmp_dir: dir
  } do
    project(dir, fn standard ->
      assert statuses(standard) == [:unknown, :unknown]
      assert [iso, reliability] = Recommendation.gaps(assess(standard), standard, nil)
      assert iso["next_step"] =~ "watch/3"
      assert reliability["next_step"] =~ "fixed seeds"
      refute Enum.any?(standard.checks, &Config.local?/1)
      save(output(17, :passed, 1, false), output(41, :failed, 0, false))
      refute File.read!(Capture.path()) =~ "omit this"
      report = assess(standard)

      assert [
               %{actual: 1, evidence: %{findings: [%{"children" => 1}]}},
               %{actual: 1, evidence: %{findings: [%{"outcomes" => ["passed", "failed"]}]}}
             ] = report.results

      assert [isolation, reliability] = Recommendation.gaps(report, standard, nil)
      assert isolation["next_step"] =~ "test/example_test.exs:12"
      assert reliability["next_step"] =~ "17, 41"
      assert isolation["verify"] == ~w(mix plumbline --only test_isolation)
      assert reliability["verify"] == ~w(mix plumbline --only test_reliability)
      assert statuses(Config.focus!(standard, "test_evidence")) == [:drift, :drift]
      assert statuses(Config.focus!(standard, "test_isolation")) == [:drift]
      assert statuses(Config.focus!(standard, "test_reliability")) == [:drift]
      save(output(17, :failed, 0, true), output(41, :failed, 0, false))
      assert statuses(standard) == [:drift, :met]
      assert [env] = Recommendation.gaps(assess(standard), standard, nil)
      assert env["next_step"] =~ "Restore the application setting"
      save(output(17, :passed, 1, true), output(41, :passed, 0, false))
      assert [both] = Recommendation.gaps(assess(standard), standard, nil)
      assert both["next_step"] =~ "children and restore"
      save(output(17, :passed, 0, false), output(41, :passed, 0, false))
      assert statuses(standard) == [:met, :met]
      File.write!(@file_path, "# changed")
      assert statuses(standard) == [:unknown, :unknown]
    end)
  end

  test "rejects stale, malformed, incomplete and mismatched evidence", %{tmp_dir: dir} do
    project(dir, fn standard ->
      save(output(17, :passed, 0, false), output(41, :passed, 0, false))
      data = JSON.decode!(File.read!(Capture.path()))
      [a, b] = data["runs"]
      [row] = b["cases"]

      for invalid <- [
            %{data | "at" => data["at"] - 3600},
            %{data | "at" => data["at"] + 3600},
            %{data | "files" => ["other"]},
            %{data | "project" => "other"},
            %{data | "runs" => []},
            %{},
            nil
          ] do
        File.write!(Capture.path(), JSON.encode!(invalid))
        assert statuses(standard) == [:unknown, :unknown]
      end

      for runs <- [
            [a],
            [a, a],
            [a, b, b],
            [a, nil],
            [a, %{b | "cases" => [nil]}],
            [a, %{b | "total" => 2}],
            [a, %{b | "total" => 2, "cases" => [row, row]}],
            [a, %{b | "cases" => [%{row | "name" => "other"}]}],
            [a, %{b | "cases" => [%{row | "parameters" => 1}]}],
            [a, %{b | "cases" => [%{row | "outcome" => "skipped"}]}],
            [a, %{b | "cases" => [%{row | "outcome" => "invalid"}]}]
          ] do
        File.write!(Capture.path(), JSON.encode!(%{data | "runs" => runs}))
        assert statuses(standard) == [:met, :unknown]
      end

      for cleanup <- [
            [],
            [nil],
            a["cleanup"] ++ a["cleanup"],
            [%{"children" => -1, "env_changed" => false}]
          ] do
        File.write!(
          Capture.path(),
          JSON.encode!(%{data | "runs" => [%{a | "cleanup" => cleanup}, b]})
        )

        assert statuses(standard) == [:unknown, :met]
      end
    end)
  end

  test "an incomplete command cannot reuse an older pass", %{tmp_dir: dir} do
    project(dir, fn standard ->
      save(output(17, :passed, 0, false), output(41, :passed, 0, false))

      for bad <- [{"", 1}, output(42, :passed, 0, false), {:error, :timeout}] do
        assert_raise Mix.Error, ~r/Incomplete ExUnit/, fn ->
          TaskCLI.capture(fn _, _, _ -> bad end)
        end

        assert statuses(standard) == [:unknown, :unknown]
      end

      File.write!(".plumbline.exs", "[:test]")
      assert_raise Mix.Error, ~r/Configure one/, fn -> TaskCLI.run([]) end
    end)
  end

  test "the selection requires explicit files and distinct seeds" do
    for options <- [
          [],
          [files: [nil]],
          [files: ["--help.exs"]],
          [files: ["../demo.exs"]],
          [files: [@file_path, @file_path]],
          [seeds: [1, 1]] ++ @selection,
          [seeds: [1]] ++ @selection,
          [only: [:other]] ++ @selection,
          [max_age: 0] ++ @selection
        ] do
      assert_raise ArgumentError, fn -> TestEvidence.checks(options) end
    end

    assert [%{fact: "test_isolation", metadata: %{provider: {TestEvidence, opts}}}] =
             TestEvidence.checks([only: [:isolation]] ++ @selection)

    assert opts[:seeds] == [17]

    assert [%{fact: "test_reliability"}] =
             TestEvidence.checks([only: [:reliability]] ++ @selection)

    assert :ok = TestEvidence.watch(%{async: false}, :demo, :probe)
    assert capture_io(fn -> TaskCLI.run(["--help"]) end) =~ "plumbline.capture"
    assert_raise Mix.Error, fn -> TaskCLI.run(["--bad"]) end
  end
end
