defmodule Plumbline.EvidenceTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.{Config, Evidence}

  @moduletag :tmp_dir

  defmodule Count do
    @behaviour Plumbline.Plugin
    @impl true
    def check,
      do: [
        Plumbline.Check.new!("low", "count", min: 3),
        Plumbline.Check.new!("adjust", "count", min: 5, repairable: true)
      ]

    @impl true
    def observe(["count"], _), do: {%{"count" => 1}, evidence: %{"count" => %{source: "fixture"}}}

    @impl true
    def recommend(row),
      do:
        {"Review #{row.evidence.source} for #{row.action}.",
         ["mix", "test", "test/count_test.exs"]}

    @impl true
    def prompt(%{action: :plan}), do: "Plan the count adjustment and run the count tests."
    def prompt(_), do: nil
  end

  defp project(dir, config \\ [], fun) do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule EvidenceFixture.MixProject do
      use Mix.Project
      def project, do: [app: :evidence_fixture, version: "0.1.0"]
    end
    """)

    Mix.Project.in_project(
      :evidence_fixture,
      dir,
      [build_path: Path.join(dir, "build")] ++ config,
      fn _ ->
        File.write!(".plumbline.exs", "[:format, {:inventory, only: [:usage_rules]}]")
        fun.(Path.join(Mix.Project.manifest_path(), "plumbline/assessment.json"))
      end
    )
  end

  defp report(opts) do
    command = fn "mix", ["format" | _], _ ->
      send(self(), :format)
      {"Format lib/demo.ex", 1}
    end

    capture_io(fn -> CLI.report(command, [agent: true] ++ opts) end) |> JSON.decode!()
  end

  test "climb limits only the output and preserves the full failed assessment", %{tmp_dir: dir} do
    project(dir, fn path ->
      limited = report(mode: :climb, limit: 1)
      assert_received :format
      assert length(limited["gaps"]) == 1
      assert length(limited["checks"]) == 2
      prompt = hd(limited["gaps"])["prompt"]
      assert prompt =~ "project.format"
      assert prompt =~ "mix plumbline --only format"
      full = report(mode: :climb)
      refute_received :format
      assert length(full["gaps"]) == 2
      assert hd(full["gaps"])["prompt"] == prompt
      refute full["passed"]
      assert [_ | _] = get_in(full, ["checks", Access.at(1), "evidence", "findings"])
      assert JSON.decode!(File.read!(path))["report"] == full
      human = capture_io(fn -> CLI.Climb.run(["--no-progress", "--limit", "1"]) end)
      assert human =~ "project.format"
      refute human =~ prompt

      assert report(mode: :assess) == full
      assert_received :format
      assert report(mode: :climb, limit: 1) == limited
      refute_received :format
      assert report(mode: :climb, fresh: true) == full
      assert_received :format

      for _ <- 1..2 do
        report(mode: :climb, only: "format")
        assert_received :format
      end

      assert JSON.decode!(File.read!(path))["report"] == full
    end)
  end

  test "climb replaces saved recommendations that lack prompts", %{tmp_dir: dir} do
    project(dir, fn path ->
      full = report(mode: :assess)
      assert_received :format
      saved = JSON.decode!(File.read!(path))
      old = update_in(saved, ["report", "gaps", Access.at(0)], &Map.delete(&1, "prompt"))
      File.write!(path, JSON.encode!(old))

      assert report(mode: :climb) == full
      assert_received :format
    end)
  end

  test "content, configuration, provider and unreadable reports invalidate reuse", %{tmp_dir: dir} do
    project(dir, fn path ->
      File.mkdir_p!("lib")
      File.mkdir_p!("test/plumbline/checks")
      report(mode: :assess)
      assert_received :format

      for file <-
            ~w(lib/a.ex test/a_test.exs test/plumbline/checks/docs.exs .formatter.exs mix.lock usage-rules.md .plumbline.exs) do
        File.write!(file, "\n", [:append])
        report(mode: :climb)
        assert_received :format
      end

      for bad <- ["{", "{}", "null", "broken"] do
        File.write!(path, bad)
        report(mode: :climb)
        assert_received :format
      end

      File.mkdir_p!(Path.join(Evidence.directory(), "mutations"))
      File.write!(Evidence.mutation("other"), "{}")
      report(mode: :climb)
      refute_received :format
      report(mode: :climb, standard: Config.standard!("project", [:format]))
      assert_received :format
    end)
  end

  test "root files, workflows and toolchain variables invalidate reuse", %{tmp_dir: dir} do
    project(dir, fn _ ->
      File.mkdir_p!(".github/workflows")
      File.write!("LICENSE", "MIT")
      report(mode: :assess)
      assert_received :format

      for file <- ~w(LICENSE .tool-versions data.json .github/workflows/release.yml) do
        File.write!(file, "\n", [:append])
        report(mode: :climb)
        assert_received :format
      end

      File.rm!("LICENSE")
      report(mode: :climb)
      assert_received :format

      path = dir <> ":" <> System.get_env("PATH", "")
      variables = %{"PATH" => path, "LANG" => "C", "ERL_AFLAGS" => "+S 1", "INVOCATION_ID" => "1"}

      for {name, value} <- variables do
        old = System.get_env(name)

        # Shells and sandboxes change some variables on every command.
        climb = fn ->
          report(mode: :climb)
          if name == "INVOCATION_ID", do: refute_received(:format), else: assert_received(:format)
        end

        try do
          System.put_env(name, value)
          climb.()
        after
          if old, do: System.put_env(name, old), else: System.delete_env(name)
        end

        climb.()
      end
    end)
  end

  test "linked pages and custom Mix inputs invalidate a saved assessment", %{tmp_dir: dir} do
    config = [
      test_paths: ["spec"],
      elixirc_paths: ["custom"],
      erlc_paths: ["erlang"],
      lockfile: "deps.lock",
      deps: [{:cart, path: "vendor/cart"}, {:other, "~> 0.1", path: "vendor/other"}]
    ]

    project(dir, config, fn _ ->
      File.write!(".plumbline.exs", "[:format, {:inventory, only: [:components]}]")
      File.write!("README.md", "## Components\n\n| [Cart](architecture/cart.md) | Core |")

      for path <- ~w(architecture spec custom erlang vendor/cart/lib vendor/other/src),
          do: File.mkdir_p!(path)

      File.write!("architecture/cart.md", "# Cart")
      full = report(mode: :assess)
      assert_received :format
      assert List.last(full["checks"])["status"] == "met"
      assert full == report(mode: :climb)
      refute_received :format
      File.write!("architecture/cart.md", "")
      fresh = report(mode: :climb)
      assert_received :format
      assert List.last(fresh["checks"])["status"] == "drift"

      for file <-
            ~w(spec/other_test.exs custom/new.ex erlang/core.erl deps.lock vendor/cart/mix.exs vendor/cart/lib/cart.ex vendor/other/src/other.erl) do
        File.write!(file, "updated")
        report(mode: :climb)
        assert_received :format
      end
    end)
  end

  test "inputs that change during a check disable reuse of its result", %{tmp_dir: dir} do
    project(dir, fn path ->
      standard = Config.standard!("project", [:format])
      report = %{"passed" => true, "checks" => [], "gaps" => [], "summary" => %{"total" => 0}}

      Evidence.report(standard, false, fn ->
        File.write!("mix.lock", "%{}")
        report
      end)

      assert %{"fingerprint" => nil, "report" => ^report} = JSON.decode!(File.read!(path))
      File.rm!("mix.lock")

      assert Evidence.report(standard, true, fn -> %{report | "passed" => false} end)["passed"] ==
               false
    end)
  end

  test "both the CLI flag and configured GitHub checks always read again", %{tmp_dir: dir} do
    project(dir, fn _ ->
      reader = fn "repos/org/pkg" ->
        send(self(), :read)
        {:error, :timeout}
      end

      for _ <- 1..2 do
        report(mode: :climb, github: "org/pkg", reader: reader)
        assert_received :read
      end

      File.write!(".plumbline.exs", ~S([github: [repo: "org/pkg"]]))

      for _ <- 1..2 do
        report(mode: :climb, reader: reader)
        assert_received :read
      end
    end)
  end

  test "focused verification and climb leave the full assessment intact", %{tmp_dir: dir} do
    project(dir, fn path ->
      full = report(mode: :assess)
      assert_received :format
      saved = File.read!(path)

      assert [format, usage] = full["gaps"]
      assert format["next_step"] =~ "lib/demo.ex"
      assert format["verify"] == ~w(mix plumbline --only format)
      assert ["mix", "plumbline" | args] = usage["verify"]

      output =
        capture_io(fn ->
          assert catch_exit(CLI.run(["--no-progress", "--agent" | args])) == {:shutdown, 1}
        end)

      assert [%{"fact" => "inventory.usage_rules"}] = JSON.decode!(output)["checks"]

      human =
        capture_io(fn ->
          CLI.Climb.run(["--no-progress", "--only", "inventory", "--limit", "1"])
        end)

      assert human =~ "Verify with mix plumbline --only inventory.usage_rules"
      assert File.read!(path) == saved
      assert report(mode: :climb) == full
      refute_received :format
    end)
  end

  test "only rejects unknown and ambiguous names before execution", %{tmp_dir: dir} do
    project(dir, fn path ->
      File.write!(".plumbline.exs", "[a: [:format], b: [:format]]")

      assert_raise Mix.Error, ~r/Ambiguous.*project.a.format.*project.b.format/, fn ->
        report(only: "format")
      end

      assert_raise Mix.Error, ~r/Unknown.*credo/, fn -> report(only: "credo") end

      assert_raise Mix.Error, ~r/Pass --only once/, fn ->
        CLI.run(["--only", "a", "--only", "b"])
      end

      refute_received :format
      assert [%{"id" => "project.a.format"}] = report(only: "a.format")["checks"]
      assert [%{"id" => "project.b.format"}] = report(only: "project.b.format")["checks"]
      refute File.exists?(path)
    end)
  end

  test "distinct actions on a shared fact retain the plugin guidance and verification", %{
    tmp_dir: dir
  } do
    project(dir, fn _ ->
      data = report(standard: Config.standard!("project", [Count]), mode: :climb)
      assert Enum.map(data["gaps"], & &1["action"]) == ["review", "plan"]
      [review, plan] = data["gaps"]
      assert review["prompt"] =~ "required check project.low"
      assert review["prompt"] =~ "mix test test/count_test.exs"
      assert plan["prompt"] == "Plan the count adjustment and run the count tests."

      for row <- data["gaps"] do
        assert row["next_step"] == "Review fixture for #{row["action"]}."
        assert row["verify"] == ~w(mix test test/count_test.exs)
      end
    end)
  end
end
