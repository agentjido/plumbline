defmodule Plumbline.PracticesTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: Report
  alias Mix.Tasks.Plumbline.Inventory, as: InventoryTask
  alias Mix.Tasks.Plumbline.Step
  alias Plumbline.EvidenceHelper
  alias Plumbline.Plan
  alias Plumbline.Plugins.Inventory
  alias Plumbline.Plugins.Obligations
  alias Plumbline.Plugins.Practice
  alias Plumbline.TestEvents

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    :ok
  end

  test "independent CLI, CI, report and repair order share the same policy" do
    File.write!(".plumbline.exs", """
    [performance: true, components: [enabled: true, required: ["Demo"]], examples: true,
    api: true, obligations: true, usage_rules: true]
    """)

    plan = Plan.current()

    assert Enum.take(Enum.map(Plan.executions(Plan.current()), & &1.id), -6) ==
             ~w(api examples usage_rules components obligations performance)

    report = EvidenceHelper.assess(plan, ["performance", "components"], 98.0)
    assert Enum.map(report.practices, & &1.status) == [:pass, :pass, :pass, :fail, :pass, :fail]

    assert Enum.take(report.suggestions, -2) == [
             "Inspect components with mix plumbline --only components --agent.",
             "Inspect performance with mix plumbline --only performance --agent."
           ]

    assert %{"steps" => [%{"status" => "unverified"} | _]} =
             capture_io(fn -> Report.run(["--report", "--agent"]) end) |> JSON.decode!()

    assert capture_io(fn -> Report.run(["--report"]) end) =~ "Executable examples"
    assert_raise Mix.Error, fn -> Practice.resolve("unknown") end

    assert_raise Mix.Error, fn ->
      Practice.check(step: :components, required: [1])
    end

    assert_raise Mix.Error, fn -> Practice.check() end
  end

  test "component selection checks names and never requires usage rules" do
    File.write!(".plumbline.exs", ~s([components: [enabled: true, required: ["Demo"]]]))
    File.write!("components.md", "| [Other](demo.md) | Owns a value |")
    File.write!("demo.md", "# Demo")

    json =
      capture_io(fn ->
        assert_raise Mix.Error, fn -> Report.run(["--only", "components", "--agent"]) end
      end)

    assert %{"findings" => ["component_missing Demo"]} = JSON.decode!(json)
    File.write!("components.md", "| [Demo](demo.md) | Owns a value |")
    assert capture_io(fn -> Report.run(["--only", "components"]) end) =~ "components pass"

    assert capture_io(fn -> Step.run(["components", "[]"]) end) =~
             "components pass"

    assert capture_io(fn -> Report.run(["--agent", "--only", "components"]) end) =~ "pass"
  end

  test "usage checks require package inclusion even without a file list" do
    File.write!("usage-rules.md", "# Demo\n## Use\nCall Demo.new().")
    assert Practice.run(:usage_rules, []).status == :fail

    File.write!("mix.exs", """
    defmodule PracticeConsumer.MixProject do
      use Mix.Project
      def project, do: [app: :practice_consumer, version: "0.1.0", package: [files: ["usage-rules.md"]]]
    end
    """)

    Mix.Project.in_project(:practice_consumer, ".", fn _ ->
      # A nested Mix project can add an application header to shell messages.
      json = capture_io(fn -> Report.run(["--only", "usage_rules", "--agent"]) end)
      assert %{"step" => "usage_rules", "status" => "pass"} = JSON.decode!(json)
      assert capture_io(fn -> Step.run(["usage_rules"]) end) =~ "usage_rules pass"

      assert_raise Mix.Error, ~r/Enable inventory/, fn -> InventoryTask.run([]) end
      File.write!(".plumbline.exs", "[inventory: [enabled: true, usage_rules: true]]")

      {:inventory, _, %{args: ["plumbline.inventory", json]}} =
        List.keyfind(Plan.current(), :inventory, 0)

      for args <- [[], [json]] do
        assert capture_io(fn -> InventoryTask.run(args) end) =~ "Inventory passed."
      end

      File.write!("usage-rules.md", "# Demo")
      assert Practice.run(:usage_rules, []).status == :fail
    end)
  end

  test "API needs each declared module and contract file" do
    assert Practice.run(:api, []).status == :fail
    File.mkdir_p!("test/plumbline")
    file = "test/plumbline/demo_test.exs"
    File.write!(file, "use Plumbline.APICase")
    row = %{file: file, name: "test public API of Demo"}
    assert Practice.run(:api, [], events([row])).status == :fail
    cmd = events([Map.put(row, :api_module, "Demo")])
    assert Practice.run(:api, ["Demo"], cmd).status == :pass
    assert Practice.run(:api, [file], cmd).status == :fail
    assert ["missing passing test Gone"] = Practice.run(:api, ["Demo", "Gone"], cmd).findings
    assert Practice.run(:api, [], events([])).status == :fail
  end

  test "lesson coverage is per directory and skips cannot satisfy a lesson" do
    dir = "examples/01_one/01_01_first"
    File.mkdir_p!(dir)
    file = dir <> "/demo_test.exs"
    File.touch!(file)
    assert Practice.run(:examples, [], events([%{file: file}])).status == :pass
    assert Practice.run(:examples, [], events([%{file: file, status: "skip"}])).status == :fail
    File.mkdir_p!("examples/01_one/01_02_second")

    assert ["missing passing test examples/01_one/01_02_second"] =
             Practice.run(:examples, [], events([%{file: file}])).findings
  end

  test "a static declaration cannot satisfy a missing test, and repeated requirements run once" do
    File.mkdir_p!("test/contracts")
    path = "test/contracts/demo.obligations.md"
    File.write!(path, "---\nmodules:\n  - Demo\n---\n### app.I1\n- **must:** Return a value.\n")
    ids = ["app.I1", "app.I1"]
    assert Inventory.assess(%{"covenants" => ["Demo"]}, nil) == []
    assert Practice.run(:obligations, ids, events([])).status == :fail
    assert Practice.run(:obligations, ids, events([%{obligation: "app.I1"}])).status == :pass

    File.write!("test/contracts/missing.obligations.md", "---\nmodules:\n  - Elsewhere\n---\n")

    assert ["test/contracts/missing.obligations.md missing obligation ID"] =
             Practice.run(:obligations, ids, events([%{obligation: "app.I1"}])).findings
  end

  test "an explicit empty owner list is valid only for retired declarations" do
    File.mkdir_p!("test/contracts")
    path = "test/contracts/old.obligations.md"
    retired = "### demo.I1\n- **must:** Keep the old form.\n- **status:** retired\n"
    empty = "---\nmodules: []\n---\n"
    File.write!(path, empty <> retired)
    assert {_, declared, []} = Inventory.obligations([])
    assert declared == %{}

    assert {_, %{}, ["test/contracts missing obligation demo.I1"]} =
             Inventory.obligations(["demo.I1"])

    for text <- [
          retired,
          "---\nmodules: false\n---\n" <> retired,
          empty <> retired <> "### demo.I2\n- **must:** Reject the old form.\n"
        ] do
      File.write!(path, text)
      {_, _, issues} = Inventory.obligations([])
      assert "#{path} missing opening modules list" in issues
    end
  end

  test "Covenant declarations and tagged tests can live in different directories" do
    File.mkdir_p!("test/contracts")
    File.mkdir_p!("test/runtime")
    File.write!("test/runtime/demo_test.exs", "")
    File.write!("outside_test.exs", "")

    File.write!("test/contracts/demo.obligations.md", """
    ---
    modules: [Demo]
    ---
    ### demo.I1
    - **must:** Keep the value.
    """)

    previous = Application.fetch_env(:covenant, :test_paths)

    on_exit(fn ->
      case previous do
        :error -> Application.delete_env(:covenant, :test_paths)
        {:ok, value} -> Application.put_env(:covenant, :test_paths, value)
      end
    end)

    Application.put_env(:covenant, :test_paths, ["test"])
    assert Obligations.resolve([]).paths == ["test"]
    cmd = events([%{file: "test/runtime/demo_test.exs", obligation: "demo.I1"}])

    assert %{status: :pass, proofs: 1} =
             Practice.run(:obligations, [], fn exe, args, opts ->
               assert List.last(args) == "test"
               refute "--only" in args
               cmd.(exe, args, opts)
             end)

    Application.put_env(:covenant, :test_paths, [
      "test/runtime/**/*_test.exs",
      "test/../outside_test.exs",
      "--include",
      "test/contracts"
    ])

    assert Obligations.resolve([]).paths == ["test/contracts", "test/runtime/demo_test.exs"]
  end

  test "unrelated executions do not increase the number of passing proofs" do
    File.mkdir_p!("test/contracts")

    File.write!("test/contracts/demo.obligations.md", """
    ---
    modules:
      - Demo
    ---
    ### demo.I1 — example
    - **must:** Return a value.
    """)

    cmd = events([%{id: "related", obligation: "demo.I1"}, %{id: "unrelated"}])

    assert %{status: :pass, tests: 2, proofs: 1, obligations: 1} =
             Practice.run(:obligations, ["demo.I1"], cmd)

    assert %{status: :fail, tests: 2, proofs: 1, obligations: 2} =
             Practice.run(:obligations, ["demo.I1", "missing"], cmd)

    assert %{status: :fail, tests: 0, proofs: 0, obligations: 1} =
             Practice.run(:obligations, [], events([%{obligation: "demo.I1", status: "skip"}]))
  end

  test "obligations require both written statements and matching execution" do
    File.mkdir_p!("test/contracts")
    path = "test/contracts/demo.obligations.md"
    item = "### demo.I1 — example\n- **must:** Return a value.\n"
    File.write!(path, "---\nmodules:\n  - Demo\n---\n" <> item)
    cmd = events([%{obligation: "demo.I1"}])
    assert Practice.run(:obligations, ["demo.I1"], cmd).status == :pass
    assert Practice.run(:obligations, ["missing"], cmd).status == :fail
    File.write!(path, item <> item <> "### demo.I2\n")
    gaps = Practice.run(:obligations, [], cmd).findings
    assert "#{path} missing opening modules list" in gaps
    assert "duplicate obligation demo.I1" in gaps
    assert "missing passing test demo.I2" in gaps
    assert "#{path} demo.I2 missing must statement" in gaps
  end

  test "performance requires both tags and a successful exit" do
    File.mkdir_p!("test/perf")
    rows = [%{bench: true}, %{load: true}]
    assert %{status: :pass, tests: 2} = Practice.run(:performance, [], events(rows))
    assert Practice.run(:performance, [], events(rows, 1)).status == :fail
    assert Practice.run(:performance, [], events([%{load: true, bench: true}])).status == :fail

    assert ["missing passing test bench"] =
             Practice.run(:performance, [], events([%{load: true}])).findings
  end

  test "formatter ignores excluded tests and records selected outcomes" do
    assert {:ok, nil} = TestEvents.init([])

    body =
      capture_io(fn ->
        for state <- [nil, {:skipped, "later"}, {:failed, []}, {:excluded, "other"}] do
          test = %{name: :sample, state: state, tags: %{file: "demo.exs", line: 3}}
          TestEvents.handle_cast({:test_finished, test}, nil)
        end

        TestEvents.handle_cast(:other, nil)
      end)

    assert length(String.split(body, "\n", trim: true)) == 3
    for status <- ~w(pass skip fail), do: assert(body =~ status)
  end

  defp events(rows, status \\ 0) do
    fn "mix", ["test" | args], opts ->
      all = "Plumbline.TestEvents.All" in args
      assert all or "Plumbline.TestEvents" in args
      assert {"MIX_ENV", "test"} in opts[:env]

      records =
        Enum.map_join(rows, "\n", fn row ->
          "PLUMBLINE_TEST " <>
            JSON.encode!(
              Map.merge(
                %{id: "Demo.test", file: "test/demo.exs", line: 1, name: "demo", status: "pass"},
                row
              )
            )
        end)

      if all,
        do: {records <> "\nPLUMBLINE_SUITE #{length(rows)}", status},
        else: {records, status}
    end
  end
end
