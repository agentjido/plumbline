defmodule Plumbline.Plugins.LLMTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline.{Climb, Llm}
  alias Plumbline.{Assessment, Config, Evidence, Project, Recommendation}
  alias Plumbline.Plugins.LLM.{Score, Trials}

  @moduletag :tmp_dir

  test "each answer runs in a fresh Harness BEAM, including failing answers", %{tmp_dir: dir} do
    {:ok, _} = Application.ensure_all_started(:jido_harness)
    log = Path.join(dir, "pids")
    tests = Path.join(dir, "acceptance_test.exs")

    File.write!(tests, """
    defmodule CheckAnswer do
      use ExUnit.Case
      test "value" do
        File.write!(#{inspect(log)}, System.pid() <> "\\n", [:append])
        assert Answer.value() == 42
      end
    end
    """)

    target = %{tests: tests, scenarios: ["value"]}

    for value <- [41, 42] do
      code = """
      false = Code.ensure_loaded?(Answer)
      false = Node.alive?()
      false = File.exists?("reference.ex")
      defmodule Answer do
        def value, do: #{value}
      end
      """

      assert Score.evaluate(target, code) == %{"value" => value == 42}
    end

    assert [first, second] = File.read!(log) |> String.split()
    assert length(Enum.uniq([first, second, System.pid()])) == 3
    refute Code.ensure_loaded?(Answer)
    assert {:compilation, reason} = Score.evaluate(target, "defmodule Answer do")
    assert reason =~ "answer.ex"
  end

  test "the standalone task checks a reference without selecting the plugin" do
    assert capture_io(fn -> Llm.run(~w(--list)) end) =~ "custom_plugin"
    assert capture_io(fn -> Llm.run(["-h"]) end) =~ "--replay"
    assert_raise Mix.Error, fn -> Llm.run(~w(custom_plugin --live a --replay b)) end
    assert_raise Mix.Error, fn -> Llm.run(["../escape"]) end

    assert_raise Mix.Error, ~r/invalid --prompt/, fn ->
      Llm.run(~w(custom_plugin --prompt ../escape))
    end

    assert_raise Mix.Error, ~r{Missing prompt file .*prompts/missing.txt}, fn ->
      Llm.run(~w(custom_plugin --prompt missing))
    end

    assert_raise Mix.Error, fn -> Llm.run(["absent"]) end
    assert_raise Mix.Error, fn -> Llm.run([]) end
    output = capture_io(fn -> Llm.run(~w(custom_plugin --agent)) end)
    assert JSON.decode!(output)["message"] =~ "10 scenarios"
  end

  test "missing tests, skipped cases and inconsistent exits cannot pass" do
    row = %{
      name: "test value",
      file: "test.exs",
      line: 1,
      tags: %{},
      module: "T",
      outcome: "passed"
    }

    for {cases, exit} <- [
          {[], 0},
          {[row], 1},
          {[%{row | outcome: "skipped"}], 0},
          {[%{row | outcome: "failed"}], 0},
          {[row], 124}
        ] do
      output = "PLUMBLINE_EXUNIT " <> JSON.encode!(%{cases: cases, total: length(cases)})

      assert_raise Mix.Error, ~r/Incomplete eval/, fn ->
        Score.results!({output, exit}, ["value"])
      end
    end
  end

  test "saved results drive informational reviews, fresh climb and cache invalidation", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule EvalFixture.MixProject do
      use Mix.Project
      def project, do: [app: :eval_fixture, version: "0.1.0"]
    end
    """)

    Mix.Project.in_project(:eval_fixture, dir, [build_path: Path.join(dir, "build")], fn _ ->
      File.mkdir_p!("test/plumbline/evals/demo/prompts")
      File.write!("test/plumbline/evals/demo/task.txt", "Task")
      File.write!("test/plumbline/evals/demo/prompts/beginner.txt", "First steps")
      File.write!("test/plumbline/evals/demo/prompts/copy.txt", "Task")

      File.write!(
        "test/plumbline/evals/demo/acceptance_test.exs",
        ~S|test "resolve alias", do: :ok|
      )

      File.write!("README.md", "README")
      File.write!("usage-rules.md", "Rules")
      File.write!(".plumbline.exs", "[:llm]")
      target = Trials.target!("demo")
      standard = Config.load!()
      assert standard == Config.standard!("project", llm: [targets: ["demo"]])
      assert_raise ArgumentError, fn -> Config.standard!("project", llm: [targets: []]) end
      assert_raise ArgumentError, fn -> Config.standard!("project", llm: [live: true]) end
      unknown = climb([])
      assert unknown["passed"]
      for check <- unknown["checks"], do: assert(check["status"] == "unknown")
      assert hd(unknown["gaps"])["verify"] == ["mix", "plumbline.llm", "demo"]

      prompts = Trials.prompts(target)
      assert prompts["readme"] =~ "Use the task as the spec"
      assert String.ends_with?(prompts["readme"], "Task\n\n--- README.md ---\nREADME")
      refute prompts["readme"] =~ "resolve alias"
      assert prompts["rules"] == prompts["readme"] <> "\n\n--- usage-rules.md ---\nRules"

      assert_raise Mix.Error, fn ->
        Trials.collect(prompts, "bad", fn _, _ -> {"{}", 1} end)
      end

      Trials.collect(prompts, "saved", fn model, prompt ->
        answer = if model == "opus" and prompt == prompts["rules"], do: "bad", else: "good"
        {JSON.encode!(%{is_error: false, result: "```elixir\n#{answer}\n```"}), 0}
      end)

      judge = fn code -> %{"resolve alias" => code == "good\n"} end
      assert %{current: true} = Score.replay(target, "saved", judge)
      assessment = Project.assess(standard: standard)
      assert Assessment.passed?(assessment)
      refute Assessment.met?(assessment)
      assert [%{actual: 0.75}, %{actual: 5}] = assessment.results
      assert [_, gap] = Recommendation.gaps(assessment, standard, nil)
      assert gap["next_step"] =~ "resolve alias"
      assert gap["prompt"] =~ "offline"
      assert [_, %{"actual" => 5}] = climb([])["checks"]
      assert climb(["--fresh"]) == climb([])
      check_variants(prompts, judge)

      assert %{current: true} =
               Score.replay(target, "saved", fn _ -> %{"resolve alias" => true} end)

      assert climb([])["gaps"] == []
      File.write!("NOTES.md", "Unrelated release notes")
      File.write!("test/plumbline/evals/demo/prompts/beginner.txt", "A new variant")
      assert climb([])["gaps"] == []
      File.mkdir_p!("lib")
      File.write!("lib/sample.ex", "defmodule Sample do end")
      for check <- climb([])["checks"], do: assert(check["status"] == "unknown")
      File.rm!("lib/sample.ex")
      check_invalid_reports()
      File.write!("README.md", "Changed")
      refute Score.replay(target, "saved", judge).current
      for check <- climb([])["checks"], do: assert(check["status"] == "unknown")
      File.write!("saved/01.json", "{}")
      assert_raise Mix.Error, ~r/invalid trial/, fn -> Score.replay(target, "saved", judge) end
    end)
  end

  defp check_variants(default, judge) do
    path = Evidence.llm("demo")
    original = File.read!(path)
    target = Trials.target!("demo", "beginner")
    prompts = Trials.prompts(target)

    for context <- ~w(readme rules) do
      assert prompts[context] == String.replace(default[context], "\nTask\n", "\nFirst steps\n")
    end

    Trials.collect(prompts, "variant", fn _, _ ->
      {JSON.encode!(%{is_error: false, result: "```elixir\ngood\n```"}), 0}
    end)

    assert %{prompt: "beginner", current: true, trials: [first | _]} =
             Score.replay(target, "variant", judge)

    assert first["prompt_sha256"] == Base.encode16(:crypto.hash(:sha256, prompts["readme"]))
    assert File.read!(path) == original
    assert [_, %{"actual" => 5}] = climb(["--fresh"])["checks"]

    assert_raise Mix.Error, ~r/Prompt mismatch/, fn ->
      Score.replay(Trials.target!("demo"), "variant", judge)
    end

    assert_raise Mix.Error, ~r/Prompt mismatch/, fn ->
      Score.replay(Trials.target!("demo", "copy"), "saved", judge)
    end

    File.cp!(Evidence.llm("demo", "beginner"), path)
    for check <- climb([])["checks"], do: assert(check["status"] == "unknown")
    File.write!(path, original)
  end

  defp check_invalid_reports do
    path = Evidence.llm("demo")
    %{"trials" => [first, second | rest]} = report = path |> File.read!() |> JSON.decode!()

    for rows <- [rest, [first, first | rest], [%{first | "results" => %{}}, second | rest]] do
      File.write!(path, JSON.encode!(%{report | "trials" => rows}))
      for check <- climb([])["checks"], do: assert(check["status"] == "unknown")
    end

    File.write!(path, JSON.encode!(report))
  end

  defp climb(flags) do
    capture_io(fn -> Climb.run(["--no-progress", "--agent" | flags]) end) |> JSON.decode!()
  end
end
