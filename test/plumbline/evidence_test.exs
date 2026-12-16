defmodule Plumbline.EvidenceTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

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

  test "changes to formatter inputs outside standard directories block proposals" do
    record()
    File.write!("sample.exs", "x=1\n")
    assert_stale()
    File.write!("sample.exs", "x = 1\n")
    assert Plumbline.report().state == :measured
    File.rm!("sample.exs")
    assert_stale()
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
    assert Plumbline.report().state == :measured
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
             key = Evidence.fingerprint(Plan.current())
             Evidence.save(key, Plumbline.EvidenceHelper.results(Plan.current(), [], 96.0))
             assert_stale()
           end) =~ "Cannot reuse results"

    refute File.exists?("unexpected")
    File.write!(".plumbline.exs", "[format: false]")
    Plumbline.EvidenceHelper.record([], 96.0)
    assert Plumbline.report().state == :measured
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
      assert Plumbline.report().state == :unmeasured
      assert {:error, _} = Plumbline.climb(propose: true)
    end
  end

  defp record do
    Plumbline.EvidenceHelper.record([], 96.0)
    assert {:ok, _} = Plumbline.climb(propose: true)
  end

  defp assert_stale do
    report = Plumbline.report()
    assert report.state == :stale
    assert report.measured == nil
    assert {:error, _} = Plumbline.climb(propose: true)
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
    File.write!("docs/quality-ladder.md", "first")
    initial = Evidence.fingerprint(plan)
    refute key == initial
    File.write!("docs/quality-ladder.md", "second")
    refute initial == Evidence.fingerprint(plan)
    File.rm!("docs/quality-ladder.md")
    assert key == Evidence.fingerprint(plan)
    File.touch!("files[1]")
    changed = Evidence.fingerprint(plan)
    refute key == changed
    File.touch!("files1")
    assert changed == Evidence.fingerprint(plan)
    previous = System.get_env("PLUMBLINE_TEST_MODE")

    on_exit(fn ->
      if previous,
        do: System.put_env("PLUMBLINE_TEST_MODE", previous),
        else: System.delete_env("PLUMBLINE_TEST_MODE")
    end)

    System.put_env("PLUMBLINE_TEST_MODE", "different-#{changed}")
    refute changed == Evidence.fingerprint(plan)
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
    assert Plumbline.report().measured == :type_checked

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
      assert Plumbline.report().state == :unmeasured
      assert {:error, _} = Plumbline.climb(propose: true)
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
    assert %{state: :measured, protected: :build, coverage: 96.0} = Plumbline.report()
    File.write!("mix.lock", "changed")
    assert_stale()
  end
end
