defmodule Plumbline.EvidenceTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Plumbline.Digest
  alias Plumbline.Evidence
  alias Plumbline.Plan

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!("mix.lock")
    File.write!(".formatter.exs", ~s([inputs: ["sample.exs"]]))
    File.write!("sample.exs", "x = 1\n")
    :ok
  end

  test "Mix source roots affect snapshots and reuse even outside the formatter inputs" do
    File.write!("mix.exs", """
    defmodule EvidenceFixture.MixProject do
      use Mix.Project
      def project do
        [app: :evidence_fixture, version: "0.1.0", elixirc_paths: ["lib", "maintainer"],
         test_paths: ["spec"], lockfile: "custom.lock"]
      end
    end
    """)

    Mix.Project.in_project(:evidence_fixture, ".", fn _ ->
      plan = Plan.current()
      initial = Evidence.manifest(plan)
      assert initial.complete?
      assert Evidence.snapshot(initial) == Evidence.snapshot()

      for path <-
            ~w(maintainer/llm_db/normalize.ex src/probe.erl spec/support/data.json custom.lock) do
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, "first")
        added = Evidence.manifest(plan)
        assert List.keymember?(added.files, path, 0)
        refute Evidence.snapshot(initial) == Evidence.snapshot(added)
        refute Evidence.fingerprint(plan, initial) == Evidence.fingerprint(plan, added)
        File.write!(path, "second")
        refute Evidence.snapshot(added) == Evidence.snapshot()
        refute Evidence.fingerprint(plan, added) == Evidence.fingerprint(plan)
        File.rm!(path)
        assert initial == Evidence.manifest(plan)
      end
    end)
  end

  test "a cold Dialyxir run can populate its configured caches without losing evidence" do
    File.write!("mix.exs", """
    defmodule DialyzerFixture.MixProject do
      use Mix.Project
      def project do
        [app: :dialyzer_fixture, version: "0.1.0",
         dialyzer: [plt_core_path: "priv/plts/core.plt", plt_local_path: "priv/plts/project.plt"]]
      end
    end
    """)

    Mix.Project.in_project(:dialyzer_fixture, ".", fn _ ->
      plan = Plan.current()
      initial = Evidence.manifest(plan)

      for {file, _} <- Dialyxir.Project.plts_list([]) do
        File.mkdir_p!(Path.dirname(file))
        File.write!(file, "cache")
        File.write!(file <> ".hash", "hash")
      end

      assert :ok == Evidence.verify!(plan, initial, nil)
      assert initial == Evidence.manifest(plan)

      file = Dialyxir.Project.plt_file()

      explicit = [
        {:custom, "plugin",
         %Plumbline.Contract.Spec{
           args: ["custom"],
           description: "check cache",
           inputs: [{:path, file}]
         }}
      ]

      saved = Evidence.manifest(explicit)
      File.write!(file, "updated")
      refute saved == Evidence.manifest(explicit)
      assert initial == Evidence.manifest(plan)

      File.touch!("priv/plts/project.plt/fixture.plt")

      assert_raise Mix.Error, ~r/Inputs changed/, fn ->
        Evidence.verify!(plan, initial, nil)
      end
    end)
  end

  test "changes to formatter inputs outside standard directories block proposals" do
    record()
    File.write!("sample.exs", "x=1\n")
    assert_stale()
    File.write!("sample.exs", "x = 1\n")
    assert Plumbline.Runner.report().state == :measured
    File.rm!("sample.exs")
    assert_stale()
  end

  test "CI discards an assessment if the formatter discovers a new file" do
    File.write!(".formatter.exs", ~s([inputs: ["*.exs"]]))

    capture_io(fn ->
      assert_raise Mix.Error, ~r/Inputs changed/, fn ->
        Plumbline.Runner.run(fn _, _, _ ->
          File.touch!("new.exs")
          {"| 96.25% | Total |", 0}
        end)
      end
    end)

    refute File.exists?("cover/plumbline-run.json")
  end

  test "changed file content and lock changes both invalidate a fixed plan" do
    plan = Plan.current()
    File.mkdir_p!("test/plumbline")

    for {path, text} <- [
          {"sample.exs", "x = 2\n"},
          {"test/plumbline/standard.lock", "plumbline 1\nthrough build\n"}
        ] do
      capture_io(fn ->
        assert_raise Mix.Error, ~r/Inputs changed/, fn ->
          Plumbline.Runner.run(plan, fn _, _, _ ->
            File.write!(path, text)
            {"| 96.25% | Total |", 0}
          end)
        end
      end)

      refute File.exists?("cover/plumbline-run.json")
    end
  end

  test "literal word lists use Elixir string escapes and modifiers" do
    for words <- [~S|~w(\x73ample.exs)|, "~W(sample.exs)s"] do
      File.write!(".formatter.exs", "[inputs: #{words}]")
      File.write!("sample.exs", "x = 1\n")
      record()
      File.write!("sample.exs", "x=1\n")
      assert_stale()
    end
  end

  test "subdirectory formatters track new files and respect exclusions without running code" do
    File.write!(".formatter.exs", """
    File.touch!("should-not-run")
    [subdirectories: ["apps/*"]]
    """)

    File.mkdir_p!("apps/demo")
    File.write!("apps/demo/.formatter.exs", ~s([inputs: ["*.ex"], excludes: ["ignored.ex"]]))
    record()
    File.touch!("apps/demo/ignored.ex")
    assert Plumbline.Runner.report().state == :measured
    File.touch!("apps/demo/new.ex")
    assert_stale()
    refute File.exists?("should-not-run")
  end

  test "dynamic input selectors cannot produce a reusable pass or execute on read" do
    File.write!(".formatter.exs", """
    File.touch!("unexpected")
    [inputs: Path.wildcard("*.exs")]
    """)

    assert capture_io(:stderr, fn ->
             plan = Plan.current()
             refute Evidence.manifest(plan).complete?
             key = Evidence.fingerprint(plan)
             Evidence.save(key, Plumbline.EvidenceHelper.results(Plan.current(), [], 96.0))
             assert_stale()
           end) =~ "Cannot reuse results"

    refute File.exists?("unexpected")
    File.write!(".plumbline.exs", "[format: false]")
    Plumbline.EvidenceHelper.record([], 96.0)
    assert Plumbline.Runner.report().state == :measured
    refute File.exists?("unexpected")
  end

  test "both component checks track linked pages as literal paths" do
    path = "docs/other/page[1].md"
    File.mkdir_p!("docs/other")
    File.write!("components.md", "| [Probe](#{path}) | Owns this page |")

    for key <- [:components, :inventory] do
      File.write!(".plumbline.exs", "[#{key}: true]")
      File.write!(path, "# Probe")
      record()
      File.write!(path, "")
      assert_stale()
      File.rm!(path)
      assert_stale()
    end
  end

  test "old and unknown evidence formats cannot support a lock proposal" do
    record()
    path = "cover/plumbline-run.json"
    saved = path |> File.read!() |> JSON.decode!()

    for legacy <- [
          Map.put(saved, "version", 2),
          Map.delete(saved, "version"),
          Map.put(saved, "version", 999),
          Map.delete(saved, "key"),
          Map.update!(saved, "order", &tl/1),
          Map.update!(saved, "order", &["compile" | &1])
        ] do
      File.write!(path, JSON.encode!(legacy))
      assert Plumbline.Runner.report().state == :unmeasured
      assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    end
  end

  defp record do
    Plumbline.EvidenceHelper.record([], 96.0)
    assert {:ok, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
  end

  defp assert_stale do
    report = Plumbline.Runner.report()
    assert report.state == :stale
    assert report.measured == nil
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
  end

  defmodule Links do
    @behaviour Plumbline.Plugin

    @impl true
    def plan(context, opts) do
      root = context.root

      inputs =
        Keyword.get(opts, :inputs, [
          {:glob, "docs/**/*.md"},
          {:env, "PLUMBLINE_TEST_MODE"},
          {:path, Path.join(root, "files[1]")}
        ])

      {:ok,
       %Plumbline.Contract.Spec{args: ["docs.verify"], description: "Check links", inputs: inputs}}
    end
  end

  test "a plugin tracks additional paths, pattern membership and environment inputs" do
    File.write!(".plumbline.exs", "[plugins: [#{inspect(Links)}]]")
    plan = Plan.current()
    File.mkdir_p!("docs")
    key = Evidence.fingerprint(plan)
    snapshot = Evidence.snapshot()
    File.write!("docs/quality-ladder.md", "first")
    initial = Evidence.fingerprint(plan)
    refute key == initial
    refute snapshot == Evidence.snapshot()
    File.write!("docs/quality-ladder.md", "second")
    refute initial == Evidence.fingerprint(plan)
    File.rm!("docs/quality-ladder.md")
    assert key == Evidence.fingerprint(plan)
    File.touch!("files[1]")
    changed = Evidence.fingerprint(plan)
    refute key == changed
    refute snapshot == Evidence.snapshot()
    File.touch!("files1")
    assert changed == Evidence.fingerprint(plan)
    previous = System.get_env("PLUMBLINE_TEST_MODE")

    on_exit(fn ->
      if previous,
        do: System.put_env("PLUMBLINE_TEST_MODE", previous),
        else: System.delete_env("PLUMBLINE_TEST_MODE")
    end)

    snapshot = Evidence.snapshot()
    System.put_env("PLUMBLINE_TEST_MODE", "different-#{changed}")
    refute changed == Evidence.fingerprint(plan)
    refute snapshot == Evidence.snapshot()
    assert [{"PLUMBLINE_TEST_MODE", value}] = Evidence.manifest(plan).env
    assert value == Digest.hash("different-#{changed}")
  end

  test "saved results contain one valid observation per planned check" do
    plan = Plan.current()

    capture_io(fn ->
      Plumbline.Runner.run(plan, fn _, _, _ -> {"| 96.25% | Total |", 0} end)
    end)

    path = "cover/plumbline-run.json"
    saved = JSON.decode!(File.read!(path))
    assert %{"version" => 3, "observations" => rows} = saved
    assert rows["coverage"]["metrics"]["line_percent"] == 96.25
    refute Map.has_key?(saved, "doctor")
    assert Plumbline.Runner.report().measured == :type_checked

    incomplete =
      saved
      |> update_in(["order"], &List.delete(&1, "compile"))
      |> update_in(["observations"], &Map.delete(&1, "compile"))

    File.write!(path, JSON.encode!(incomplete))
    assert {:unmeasured, []} = Evidence.read(plan)

    for corrupt <- [
          Map.delete(rows, "compile"),
          Map.put(rows, "invented", rows["compile"]),
          Map.put(rows, "compile", nil),
          put_in(rows, ["compile", "exit_code"], "ok"),
          put_in(rows, ["compile", "findings"], [%{"message" => 12}]),
          put_in(rows, ["coverage", "metrics"], %{}),
          put_in(rows, ["coverage", "metrics", "line_percent"], 101)
        ] do
      File.write!(path, JSON.encode!(Map.put(saved, "observations", corrupt)))
      assert Plumbline.Runner.report().state == :unmeasured
      assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    end
  end

  test "plugin globs do not turn lock review or Plumbline output into source changes" do
    File.write!(".plumbline.exs", """
    [plugins: [{#{inspect(Links)}, inputs: [glob: "**/*.lock", glob: "cover/**/*"]}]]
    """)

    record()
    initial = Evidence.snapshot()
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough build\n")
    assert Evidence.snapshot() == initial
    File.write!("cover/plumbline.txt", "99.95%")
    File.mkdir_p!("test/contracts")
    File.touch!("test/contracts/coverage.json")
    File.touch!("test/contracts/coverage.static.json")
    assert Evidence.snapshot() == initial
    assert %{state: :measured, protected: :build, coverage: 96.0} = Plumbline.Runner.report()
    File.write!("mix.lock", "changed")
    assert_stale()
  end
end
