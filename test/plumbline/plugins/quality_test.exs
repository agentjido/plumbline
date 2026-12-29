defmodule Plumbline.Plugins.QualityTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.{Assessment, Config, Project}
  alias Plumbline.Plugins.Mix.{Doctor, PlumblineCredo}

  @moduletag :tmp_dir

  # Copied BEAMs retain their original compile source.
  @lib Path.expand("lib")

  defmodule Documentation do
    def checks(_), do: [package_rules: [only: [:guides, :module_groups]]]
  end

  defp project(dir, fun) do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule QualityFixture.MixProject do
      use Mix.Project
      def project do
        [app: :quality_fixture, version: "0.1.0", docs: &docs/0,
         package: [files: ["lib", "usage-*.md", #{inspect(@lib)}]]]
      end
      def docs, do: [groups_for_modules: [Core: [Plumbline]], extras: [{"guides/intro.md", []}],
                     groups_for_extras: [Guides: ~r/^guides/]]
    end
    """)

    Mix.Project.in_project(:quality_fixture, dir, [build_path: Path.join(dir, "build")], fn _ ->
      File.mkdir_p!("guides")
      File.write!("guides/intro.md", "Intro")
      File.write!("usage-rules.md", "# Rules\n## Start\nUse the library.\n")
      File.mkdir_p!("test")

      File.write!("test/root_test.exs", """
      defmodule RootTest do
        use Plumbline.APICase
        public_api Plumbline do
          @function assess: 2
          @spec assess(Plumbline.Standard.t(), map(), keyword()) :: Plumbline.Assessment.t()
          @function climb: 1
          @spec climb(Plumbline.Assessment.t(), keyword()) :: [map()]
          @spec met?(Plumbline.Assessment.t()) :: boolean()
          @spec passed?(Plumbline.Assessment.t()) :: boolean()
        end
      end
      """)

      File.mkdir_p!(Mix.Project.compile_path())
      copy_beam(Plumbline)
      fun.()
    end)
  end

  defp copy_beam(module) do
    name = "#{module}.beam"

    File.cp!(
      List.to_string(:code.where_is_file(String.to_charlist(name))),
      Path.join(Mix.Project.compile_path(), name)
    )
  end

  defp compile_fixture("mix", ["compile", "--warnings-as-errors"], _), do: {"", 0}

  defp assess(entries, command \\ &compile_fixture/3) do
    Project.assess(standard: Config.standard!("project", entries), command: command)
  end

  test "documentation and inventory subsets compose and leave other conventions alone", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      File.mkdir_p!("examples/01_intro/02_01_bad")
      File.write!("examples/demo.exs", "raise :never_run")
      File.write!("components.md", "bad")

      File.write!(
        ".plumbline.exs",
        "[docs: [#{inspect(Documentation)}], inventory: [only: [:usage_rules]]]"
      )

      result = Project.assess(command: &compile_fixture/3)
      assert Assessment.passed?(result)

      assert Enum.map(result.results, & &1.id) ==
               ~w(project.docs.package_rules.guides project.docs.compile project.docs.package_rules.module_groups project.inventory.usage_rules)

      copy_beam(Plumbline.Check)
      File.write!("guides/extra.livemd", "Missing")
      File.rm!("guides/intro.md")
      [guide, _, groups, _] = Project.assess(command: &compile_fixture/3).results
      assert guide.actual == 2
      assert guide.evidence.output =~ "guides/extra.livemd"
      assert groups.evidence.output =~ "Plumbline.Check"

      report =
        capture_io(fn -> CLI.report(&compile_fixture/3, mode: :climb, agent: true, limit: 1) end)
        |> JSON.decode!()

      assert hd(report["gaps"])["next_step"] =~ "ExDoc extras"
      [examples, lessons] = assess(package_rules: [only: [:examples, :lessons]]).results
      assert examples.evidence.output =~ "examples/README.md"
      assert lessons.actual == 3
      File.write!("examples/01_intro/02_01_bad/README.md", "Run mix test.")
      assert hd(assess(package_rules: [only: [:lessons]]).results).actual == 2
      File.mkdir_p!("lib/examples")
      File.write!("lib/examples/run.exs", "")
      assert hd(assess(package_rules: [only: [:examples]]).results).actual == 2
    end)
  end

  test "usage rules must ship, and listed guides must be grouped", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!("usage-rules.md", "# Start\n## Usage\nExample\n")
      File.mkdir_p!("guides")
      File.write!("guides/start.md", "")

      Mix.Project.in_project(:ungrouped, dir, [docs: [extras: ["guides/start.md"]]], fn _ ->
        [row] = assess(package_rules: [only: [:navigation]]).results
        assert row.evidence.output =~ "groups_for_extras"
      end)

      for package <- [
            [],
            [files: ["lib", "README.md"]],
            [files: ["*.md"], exclude_patterns: [~r/usage/]]
          ] do
        Mix.Project.in_project(:unpublished, dir, [package: package], fn _ ->
          [row] = assess(inventory: [only: [:usage_rules]]).results
          assert row.status == :drift
          assert row.actual == 1
          assert row.evidence.output =~ "package files"
        end)
      end

      Mix.Project.in_project(:published, dir, [package: [files: ["usage-rules.md"]]], fn _ ->
        assert Assessment.met?(assess(inventory: [only: [:usage_rules]]))
      end)
    end)
  end

  test "module filters and remote extras match the scope of ExDoc", %{tmp_dir: dir} do
    docs = [
      filter_modules: ~r/^Elixir\.Plumbline$/,
      groups_for_modules: [Core: [Plumbline]],
      extras: ["https://example.org/guide"]
    ]

    Mix.Project.in_project(
      :filtered,
      dir,
      [docs: docs, package: [files: [@lib]], build_path: Path.join(dir, "build")],
      fn _ ->
        File.mkdir_p!(Mix.Project.compile_path())
        copy_beam(Plumbline)
        copy_beam(Plumbline.Check)
        assert Assessment.passed?(assess(package_rules: [only: [:module_groups, :guides]]))
      end
    )
  end

  test "owners, linked pages, load and benchmark tests have separate findings", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      entries = [inventory: [only: [:components, :load, :bench], components: ["Core"]]]
      assert Enum.map(assess(entries).results, & &1.actual) == [1, 1, 1]
      row = "| [Core](core.md) | Maintainers |\n"
      File.write!("README.md", "## Components\n" <> row <> row <> "| [Other](../away.md) | |\n")
      File.mkdir_p!("test/perf")
      File.write!("test/perf/run_test.exs", "@moduletag :load")
      assert hd(assess(inventory: [only: [:load]]).results).status == :drift

      File.write!(
        "test/perf/run_test.exs",
        "# @tag :bench\n@moduletag :load\ntest \"load\", do: :ok"
      )

      File.mkdir_p!("test/bench")
      File.write!("test/bench/read_bench.exs", "# empty")
      [components, load, bench] = assess(entries).results
      assert components.evidence.output =~ "duplicate"
      assert components.evidence.output =~ "core.md"
      assert components.evidence.output =~ "Other"
      assert load.status == :met
      assert bench.status == :drift
      File.write!("README.md", "## Components\n" <> row)
      File.write!("core.md", "# Core")
      File.write!("test/bench/read_bench.exs", "Benchee.run(%{})")
      assert Assessment.passed?(assess(entries))

      assert hd(assess(inventory: [only: [:components], components: ["Unknown"]]).results).evidence.output =~
               "Unknown"
    end)
  end

  test "performance inventory follows actual test scope and rejects a dual purpose case", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/perf")
      file = "test/perf/scope_test.exs"

      check = fn source ->
        File.write!(file, source)
        Enum.map(assess(inventory: [only: [:load, :bench]]).results, & &1.status)
      end

      assert check.("""
             defmodule A do
               @moduletag :load
               @tag :bench
               test "both", do: :ok
             end
             defmodule B do
               test "untagged", do: :ok
               @tag :bench
             end
             """) == [:drift, :drift]

      assert check.("""
             describe "slow" do
               @describetag :load
               test "load", do: :ok
             end
             @tag bench: true
             test "timing", do: :ok
             """) == [:met, :met]

      assert check.(~s(@tag :bench\n test "bench", do: :ok\n test "other", do: :ok)) == [
               :drift,
               :met
             ]

      assert check.("invalid (") == [:drift, :drift]
    end)
  end

  test "reject empty, unknown or contradictory selections" do
    for entry <- [
          {:inventory, only: []},
          {:package_rules, only: [:bad]},
          {:doctor, only: [:specs, :specs]},
          {:inventory, components: [""]},
          {:inventory, only: [:load], components: ["Demo"]}
        ] do
      assert_raise ArgumentError, fn -> Config.standard!("bad", [entry]) end
    end
  end

  test "the two Credo policies and three analysis commands stay independent", %{tmp_dir: dir} do
    assert File.regular?(List.last(PlumblineCredo.command().args))
    {config, _} = Code.eval_file(List.last(PlumblineCredo.command().args))
    assert length(hd(config.configs).checks.enabled) == 29

    File.cd!(dir, fn ->
      File.write!(".reach.exs", "[]")

      result =
        assess([:credo, :plumbline_credo, :dialyzer, :ex_dna, :reach], fn
          "mix", ["credo" | _], _ -> TestHelper.credo("one finding", "lib/sample.ex", 1)
          "mix", _, _ -> {"one finding", 1}
        end)

      assert Enum.map(result.results, & &1.evidence.command) == [
               ~w(mix credo --strict --format json),
               ["mix" | PlumblineCredo.command().args],
               ~w(mix dialyzer --list-unused-filters),
               ~w(mix ex_dna --max-clones 0),
               ~w(mix reach.check --arch)
             ]

      for row <- result.results do
        assert row.status == :drift
        assert row.evidence.output =~ "one finding"
      end
    end)
  end

  test "analysis guidance identifies the finding and gives a focused verification command", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      File.write!(".plumbline.exs", "[:credo, :dialyzer, :ex_dna, :reach]")

      command = fn
        "mix", ["credo" | _], _ ->
          TestHelper.credo("Remove the unused alias.", "lib/sample.ex", 4)

        "mix", ["dialyzer" | _], _ ->
          {"Read mix.exs\nlib/sample.ex:18:call_with_opaque", 2}

        "mix", ["ex_dna" | _], _ ->
          {~s(The task "ex_dna" could not be found), 1}
      end

      output = capture_io(fn -> CLI.report(command, agent: true) end)
      assert [credo, dialyzer, duplicates, reach] = JSON.decode!(output)["gaps"]
      assert credo["next_step"] =~ "Remove the unused alias."
      assert credo["next_step"] =~ "lib/sample.ex:17:3"
      assert dialyzer["next_step"] =~ "lib/sample.ex:18"
      assert duplicates["next_step"] =~ "Add ExDNA"
      assert reach["next_step"] =~ ".reach.exs"

      for gap <- [credo, dialyzer, duplicates, reach] do
        assert gap["verify"] == ["mix", "plumbline", "--only", gap["fact"]]
      end
    end)
  end

  defp doctor_row do
    %{
      file: "lib/example.ex",
      module: "Plumbline",
      functions: 10,
      missed_docs: 1,
      missed_specs: 1,
      has_module_doc: true,
      has_struct_type_spec: true,
      properties: [is_exception: false],
      is_protocol_implementation: false
    }
  end

  defp doctor(rows \\ [doctor_row()]) do
    {"PLUMBLINE_DOCTOR " <> JSON.encode!(Doctor.measure(rows)), 0}
  end

  test "Doctor measures docs only for public modules and reports their missing specs first" do
    public = %{doctor_row() | file: "lib/z.ex", has_module_doc: false}

    hidden = %{
      doctor_row()
      | module: "Plumbline.Plugins.Mix.Test.Coverage",
        file: "lib/a.ex",
        missed_docs: 10,
        has_struct_type_spec: false,
        properties: [is_exception: true]
    }

    [mod, docs, specs, structs, exceptions] =
      assess([:doctor], fn _, _, _ -> doctor([hidden, public]) end).results

    assert mod.actual == 0
    assert docs.actual == 90
    assert docs.evidence.total == 10
    assert specs.evidence.total == 20
    assert ["lib/z.ex" <> _, "lib/a.ex" <> _] = specs.evidence.findings
    assert Doctor.recommend(specs) =~ "lib/z.ex"
    assert structs.actual == 50
    assert exceptions.evidence.total == 0
  end

  test "a hidden helper needs specs but no function docs" do
    helper = %{doctor_row() | module: "Plumbline.Plugins.Findings", missed_specs: 0}
    run = fn row -> assess([:doctor], fn _, _, _ -> doctor([row]) end) end

    assert Assessment.passed?(run.(helper))
    refute Assessment.passed?(run.(%{helper | missed_specs: 1}))
  end

  test "Doctor checks one report and rejects missing evidence" do
    result = assess([doctor: [only: [:specs, :function_docs]]], fn _, _, _ -> doctor() end)
    assert Enum.map(result.results, & &1.actual) == [90.0, 90.0]
    assert hd(result.results).evidence.output =~ "@spec"

    assert Doctor.recommend(hd(result.results)) =~ "Reach at least 100%"

    partial = fn _, _, _ ->
      {~s(PLUMBLINE_DOCTOR {"doctor.specs":[0,10,[]],"doctor.function_docs":[0,10,[null]]}), 0}
    end

    [specs, docs] = assess([doctor: [only: [:specs, :function_docs]]], partial).results
    assert specs.status == :met
    assert docs.status == :unknown
    assert Doctor.recommend(docs) == nil

    for run <- [{"bad report", 0}, {"", 1}, {:error, :timeout}] do
      for row <- assess([:doctor], fn _, _, _ -> run end).results,
          do: assert(row.status == :unknown)
    end

    assert_raise Mix.Error, fn -> Doctor.measure([]) end
  end

  test "Jido uses each configured threshold once and only requires configured Reach", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      command = fn
        "mix", ["run", "--no-start", "-e", "Plumbline.Plugins.Mix.Test.Coverage.run()"], _ ->
          send(self(), :coverage)
          TestHelper.output({"PLUMBLINE_LINES 91 100", 0})

        "mix", ["run" | _], _ ->
          send(self(), :doctor)
          doctor()

        "mix", ["credo" | _], _ ->
          {~s({"issues":[]}), 0}

        "mix", ["reach.check" | _], _ ->
          {"forbidden edge", 1}

        "mix", _, _ ->
          {"", 0}
      end

      result = assess([:jido], command)
      assert Assessment.passed?(result)
      assert Assessment.met?(result)
      assert Assessment.climb(result) == []
      facts = Enum.map(result.results, & &1.fact)

      for omitted <-
            ~w(reach plumbline_credo ex_dna inventory.components inventory.load inventory.bench behavior.contracts),
          do: refute(omitted in facts)

      assert "inventory.usage_rules" in facts

      for fact <- ~w(coverage doctor.function_docs doctor.specs),
          do: assert(Enum.count(facts, &(&1 == fact)) == 1)

      assert_received :coverage
      refute_received :coverage
      assert_received :doctor
      refute_received :doctor

      assert [%{rule: %{min: 90}}] = Enum.filter(result.results, &(&1.fact == "coverage"))

      File.write!(".reach.exs", "[]")
      result = assess([:jido], command)
      refute Assessment.passed?(result)
      assert [%{fact: "reach"}] = Assessment.climb(result, limit: 1)
      strict = assess([jido: [coverage: 95, docs: 100, specs: 100]], command)

      assert Enum.map(Assessment.climb(strict, limit: 4), & &1.fact) ==
               ~w(reach coverage doctor.function_docs doctor.specs)

      assert Enum.count(strict.results, &(&1.fact == "coverage")) == 1
    end)
  end

  test "Doctor and ExDoc check shipped modules even when tests compile extra sources", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule PackageFixture.MixProject do
      use Mix.Project
      def project do
        [app: :package_fixture, version: "0.1.0",
         elixirc_options: [docs: true, debug_info: true],
         elixirc_paths: ["lib", "examples", "test/support"]]
      end
    end
    """)

    Mix.Project.in_project(:package_fixture, dir, [build_path: Path.join(dir, "build")], fn _ ->
      for {path, name} <- [{"lib", "Product"}, {"examples", "Lesson"}, {"test/support", "Helper"}] do
        File.mkdir_p!(path)

        File.write!("#{path}/sample.ex", """
        defmodule PackageFixture.#{name} do
          #{if name == "Product", do: ~S(@moduledoc "Public"), else: "defstruct [:data]"}
          def run, do: :ok
        end
        """)
      end

      capture_io(fn ->
        Mix.Task.run("compile", ["--no-prune-code-paths", "--no-protocol-consolidation"])
      end)

      check = fn ->
        assert "PLUMBLINE_DOCTOR " <> output = capture_io(&Doctor.report/0)
        [_, groups] = assess([:compile, package_rules: [only: [:module_groups]]]).results
        {JSON.decode!(output), groups.evidence.findings}
      end

      {docs, groups} = check.()
      assert [0, 1, []] = docs["doctor.module_docs"]
      assert [1, 1, _] = docs["doctor.function_docs"]
      assert [1, 1, ["lib/sample.ex" <> _]] = docs["doctor.specs"]
      assert [0, 0, []] = docs["doctor.struct_types"]
      assert ["Add PackageFixture.Product " <> _] = groups

      files = ["lib", "examples/**/*.ex", "test/support"]
      Mix.ProjectStack.merge_config(package: [files: files])
      assert {%{"doctor.specs" => [3, 3, _]}, ["Add PackageFixture.Helper " <> _ | _]} = check.()

      Mix.ProjectStack.merge_config(package: [files: files, exclude_patterns: [~r{^test/}]])

      {docs, groups} = check.()
      assert [2, 2, _] = docs["doctor.specs"]
      assert [1, 1, _] = docs["doctor.struct_types"]
      assert ["Add PackageFixture.Lesson " <> _, "Add PackageFixture.Product " <> _] = groups

      File.write!(".doctor.exs", "[ignore_paths: [~r{^examples/}]]")
      Mix.ProjectStack.merge_config(docs: [filter_modules: ~r/Product$/])
      assert {%{"doctor.specs" => [1, 1, _]}, ["Add PackageFixture.Product " <> _]} = check.()

      Mix.ProjectStack.merge_config(package: [files: ["mix.exs"]])
      assert_raise Mix.Error, ~r/No compiled modules match/, &Doctor.report/0
      [_, groups] = assess([:compile, package_rules: [only: [:module_groups]]]).results
      assert groups.status == :unknown
    end)
  end

  test "bad ExDoc filters and unreadable modules do not erase guide results", %{tmp_dir: dir} do
    project(dir, fn ->
      check = fn filter ->
        docs = [
          filter_modules: filter,
          groups_for_modules: [Core: [fn meta -> is_map(meta) end]],
          extras: ["guides/intro.md"]
        ]

        Mix.ProjectStack.merge_config(docs: docs)

        result = assess([:compile, package_rules: [only: [:module_groups, :guides]]])
        assert [_, groups, %{status: :met}] = result.results
        result.errors[groups.fact] || groups.status
      end

      assert check.("^Elixir") == :met
      assert check.(fn mod, _ -> mod == Plumbline end) == :met
      assert check.(:bad) =~ "filter_modules"
      path = Path.join(Mix.Project.compile_path(), "Elixir.Plumbline.beam")
      File.write!(path, "broken")
      assert check.(nil) =~ "Recompile"
      File.rm!(path)
      assert check.(nil) =~ "mix compile"
    end)

    # A separate directory keeps the fixture's mix.exs from loading twice.
    umbrella = Path.join(dir, "umbrella")
    File.mkdir!(umbrella)

    Mix.Project.in_project(:umbrella_root, umbrella, [apps_path: "apps"], fn _ ->
      result = assess([:compile, package_rules: [only: [:module_groups]]])
      assert [%{status: :met}, groups] = result.results
      assert result.errors[groups.fact] =~ "each umbrella app"
    end)
  end

  test "climb distinguishes tool output from missing analysis tools", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".reach.exs", "[]")
      File.write!(".plumbline.exs", "[:unused_deps, :xref, :ex_dna, :reach, :credo]")

      command = fn
        "mix", ["credo" | _], _ -> {~s({"issues":[{}]}), 1}
        "mix", _, _ -> {"one finding", 1}
      end

      output = capture_io(fn -> CLI.report(command, agent: true) end)
      assert [deps, cycles, copies, reach, credo] = JSON.decode!(output)["gaps"]
      assert deps["next_step"] =~ "mix.lock"
      assert cycles["next_step"] =~ "cycle"
      assert copies["next_step"] =~ "duplicate blocks"
      assert reach["next_step"] =~ "dependency"
      assert credo["status"] == "unknown"
    end)
  end

  test "dependency prohibitions inspect direct declarations without running Mix tasks", %{
    tmp_dir: dir
  } do
    deps = [{:optional, "~> 1.0", optional: true}, {:tools, only: :prod}, {:allowed, "~> 1.0"}]

    Mix.Project.in_project(:prohibitions, dir, [deps: deps], fn _ ->
      standard =
        Config.standard!("project", [
          :compile,
          dependencies: [forbid: [:optional, :tools, :absent]]
        ])

      focused = Config.focus!(standard, "dependencies")
      result = Project.assess(standard: focused, command: fn _, _, _ -> flunk("ran Mix") end)
      assert [%{status: :drift, actual: 2, evidence: %{findings: [a, b]}}] = result.results
      assert a =~ ":optional"
      assert b =~ ":tools"
      assert [gap] = Plumbline.Recommendation.gaps(result, focused, nil)
      assert gap["next_step"] == a
      assert gap["verify"] == ~w(mix plumbline --only dependencies)
      assert Assessment.met?(assess(dependencies: [forbid: [:absent]]))
    end)
  end

  test "dependency prohibitions need a nonempty list of app names" do
    for opts <- [[], [forbid: []], [forbid: ["foo"]], [forbid: :foo], [forbid: [nil]]] do
      assert_raise ArgumentError, ~r/forbid/, fn -> Config.standard!("p", dependencies: opts) end
    end
  end

  test "only the README Components section supplies rows", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      check = fn -> hd(assess(inventory: [only: [:components], components: ["Core"]]).results) end
      row = "| [Core](core.md) | Maintainers |"
      File.write!("core.md", "# Core")

      example = """
      # Demo
      ```markdown
      ## Components
      #{row}
      ```
      ## Links
      #{row}
      """

      File.write!("README.md", example)
      assert check.().evidence.output =~ "## Components in README.md"
      File.write!("components.md", row)
      assert %{status: :drift, evidence: %{output: output}} = check.()
      assert output =~ "Move components.md into a README ## Components section."
      refute output =~ "Add Core"

      File.write!("README.md", example <> "## Components\n\n## More\n#{row}")
      assert check.().status == :drift
      File.write!("README.md", example <> "## Components\n#{row}\n## More\n#{row}")
      assert check.().status == :met
      File.write!("README.md", "## Components\n| [Core](core.md) | |")
      assert check.().evidence.output =~ "owner and linked page core.md for Core in README.md"
    end)
  end
end
