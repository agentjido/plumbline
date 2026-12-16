defmodule Plumbline.PracticesTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: Report
  alias Mix.Tasks.Plumbline.Step
  alias Plumbline.Ladder
  alias Plumbline.Plan
  alias Plumbline.Plugins.Practice
  alias Plumbline.Practices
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

    assert Enum.take(Enum.map(Plumbline.checks(), fn {args, _} -> Plumbline.name(args) end), -6) ==
             ~w(api examples usage_rules components obligations performance)

    report = Ladder.assess(plan, {:measured, ["performance", "components"], 98.0}, nil)
    assert Enum.map(report.practices, & &1.status) == [:pass, :pass, :pass, :fail, :pass, :fail]

    assert Enum.take(report.suggestions, -2) == [
             "Inspect components with mix plumbline --only components --agent.",
             "Inspect performance with mix plumbline --only performance --agent."
           ]

    assert %{"steps" => [%{"status" => "unverified"} | _]} =
             capture_io(fn -> Report.run(["--report", "--agent"]) end) |> JSON.decode!()

    assert capture_io(fn -> Report.run(["--report"]) end) =~ "Executable examples"
    assert_raise Mix.Error, fn -> Practices.resolve("unknown") end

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
    assert Practices.run(:usage_rules, []).status == :fail

    File.write!("mix.exs", """
    defmodule PracticeConsumer.MixProject do
      use Mix.Project
      def project, do: [app: :practice_consumer, version: "0.1.0", package: [files: ["usage-rules.md"]]]
    end
    """)

    Mix.Project.in_project(:practice_consumer, ".", fn _ ->
      assert Practices.run(:usage_rules, []).status == :pass
      File.write!("usage-rules.md", "# Demo")
      assert Practices.run(:usage_rules, []).status == :fail
    end)
  end

  test "API needs each declared module and contract file" do
    assert Practices.run(:api, []).status == :fail
    File.mkdir_p!("test/plumbline")
    file = "test/plumbline/demo_test.exs"
    File.write!(file, "use Plumbline.APICase")
    row = %{file: file, name: "test public API of Demo"}
    assert Practices.run(:api, [], events([row])).status == :fail
    cmd = events([Map.put(row, :api_module, "Demo")])
    assert Practices.run(:api, ["Demo"], cmd).status == :pass
    assert Practices.run(:api, [file], cmd).status == :fail
    assert ["missing passing test Gone"] = Practices.run(:api, ["Demo", "Gone"], cmd).findings
    assert Practices.run(:api, [], events([])).status == :fail
  end

  test "lesson coverage is per directory and skips cannot satisfy a lesson" do
    dir = "examples/01_one/01_01_first"
    File.mkdir_p!(dir)
    file = dir <> "/demo_test.exs"
    File.touch!(file)
    assert Practices.run(:examples, [], events([%{file: file}])).status == :pass
    assert Practices.run(:examples, [], events([%{file: file, status: "skip"}])).status == :fail
    File.mkdir_p!("examples/01_one/01_02_second")

    assert ["missing passing test examples/01_one/01_02_second"] =
             Practices.run(:examples, [], events([%{file: file}])).findings
  end

  test "obligations require both written statements and matching execution" do
    File.mkdir_p!("test/contracts")
    path = "test/contracts/demo.obligations.md"
    item = "### demo.I1 — example\n- **must:** Return a value.\n"
    File.write!(path, "---\nmodules:\n  - Demo\n---\n" <> item)
    cmd = events([%{obligation: "demo.I1"}])
    assert Practices.run(:obligations, ["demo.I1"], cmd).status == :pass
    assert Practices.run(:obligations, ["missing"], cmd).status == :fail
    File.write!(path, item <> item <> "### demo.I2\n")
    gaps = Practices.run(:obligations, [], cmd).findings
    assert "#{path} missing opening modules list" in gaps
    assert "duplicate obligation demo.I1" in gaps
    assert "missing passing test demo.I2" in gaps
    assert "#{path} demo.I2 missing must statement" in gaps
  end

  test "performance requires both tags and a successful exit" do
    File.mkdir_p!("test/perf")
    rows = [%{bench: true}, %{load: true}]
    assert %{status: :pass, tests: 2} = Practices.run(:performance, [], events(rows))
    assert Practices.run(:performance, [], events(rows, 1)).status == :fail
    assert Practices.run(:performance, [], events([%{load: true, bench: true}])).status == :fail

    assert ["missing passing test bench"] =
             Practices.run(:performance, [], events([%{load: true}])).findings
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
      assert "Plumbline.TestEvents" in args
      assert {"MIX_ENV", "test"} in opts[:env]

      {Enum.map_join(rows, "\n", fn row ->
         "PLUMBLINE_TEST " <>
           JSON.encode!(
             Map.merge(%{file: "test/demo.exs", line: 1, name: "demo", status: "pass"}, row)
           )
       end), status}
    end
  end
end
