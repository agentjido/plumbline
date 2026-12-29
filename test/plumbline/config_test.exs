defmodule Plumbline.ConfigTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.{Config, Project}

  defmodule Shared do
    def checks(opts), do: [build: [:compile, {:xref, opts}], suite: [:test]]
  end

  defmodule Recursive do
    def checks(_), do: [__MODULE__]
  end

  @moduletag :tmp_dir
  setup %{tmp_dir: dir} do
    previous = Application.fetch_env(:plumbline, :default)

    on_exit(fn ->
      case previous do
        :error -> Application.delete_env(:plumbline, :default)
        {:ok, value} -> Application.put_env(:plumbline, :default, value)
      end
    end)

    Application.delete_env(:plumbline, :default)
    %{path: Path.join(dir, ".plumbline.exs")}
  end

  defp ids(path), do: Enum.map(Config.load!(path).checks, & &1.id)

  test "file replaces the configured default and the literal baseline never redirects", %{
    path: path
  } do
    baseline = ~w(project.compile project.format project.test)
    assert ids(path) == baseline
    Application.put_env(:plumbline, :default, :jido)

    assert Enum.take(ids(path), 7) ==
             baseline ++ ~w(project.deps.unlock project.xref project.credo project.dialyzer)

    assert "project.coverage" in ids(path)
    assert "project.doctor.specs" in ids(path)
    refute "project.goals.coverage" in ids(path)
    File.write!(path, "[:plumbline_default]")
    assert ids(path) == baseline
    File.write!(path, "[:format]")
    assert ids(path) == ["project.format"]
  end

  test "both commands use the same nested order and climb limits only the gaps", %{
    path: path,
    tmp_dir: dir
  } do
    File.write!(path, "[build: [:format, :compile], suite: [:test]]")

    File.cd!(dir, fn ->
      for opts <- [[], [mode: :climb, limit: 1]] do
        json =
          capture_io(fn ->
            CLI.report(
              fn "mix", _, _ -> TestHelper.output({"failure", 1}) end,
              [agent: true] ++ opts
            )
          end)

        report = JSON.decode!(json)
        ids = ~w(project.build.format project.build.compile project.suite.test)
        assert Enum.map(report["checks"], & &1["id"]) == ids

        assert Enum.map(report["gaps"], & &1["id"]) ==
                 Enum.take(ids, Keyword.get(opts, :limit, 3))
      end
    end)
  end

  test "plugin options survive shared and nested standards", %{path: path} do
    for declaration <- [
          "[jido: [max_cycles: 3]]",
          "[{#{inspect(Shared)}, max_cycles: 3}]",
          "[xref: [max_cycles: 3]]"
        ] do
      File.write!(path, declaration)

      result =
        Project.assess(standard: Config.load!(path), command: fn "mix", _, _ -> {"", 0} end)

      row = Enum.find(result.results, &(&1.fact == "xref"))
      assert List.last(row.evidence.command) == "3"
    end
  end

  test "GitHub is explicit and uses the configured repository", %{path: path} do
    File.write!(path, ~S|[:jido, {:github, repo: "agentjido/jido_ai"}]|)

    result =
      Project.assess(
        standard: Config.load!(path),
        command: fn "mix", _, _ -> {"", 0} end,
        reader: fn "repos/agentjido/jido_ai" -> {:ok, %{"allow_squash_merge" => true}} end
      )

    assert Enum.count(result.results, &String.starts_with?(&1.fact, "github.")) == 3
    assert Enum.find(result.results, &(&1.fact == "github.allow_squash_merge")).status == :met
  end

  test "bad files never fall back to the default", %{path: path} do
    for {source, message} <- [
          {":compile", "nonempty list"},
          {"[:typo]", "unknown check"},
          {"[compile: [:test]]", "reserved"},
          {"[xref: [max_cycles: -1]]", "max_cycles"},
          {"[jido: [bad: 1]]", "bad"},
          {"[github: [repository: \"a/b\"]]", "repository"},
          {"[#{inspect(Recursive)}]", "recursive"}
        ] do
      File.write!(path, source)
      error = assert_raise ArgumentError, fn -> Config.load!(path) end
      assert error.message =~ path
      assert error.message =~ message
    end
  end

  test "matching providers retain options and conflicting options stop before collection" do
    standard = Project.standard!("build", xref: [max_cycles: 2])

    result =
      Project.assess(
        standard: standard,
        plugins: [Plumbline.Plugins.Mix.Xref],
        command: fn "mix", _, _ -> {"", 0} end
      )

    assert List.last(hd(result.results).evidence.command) == "2"

    conflicting = Project.standard!("all", [:compile, standard, :xref])

    assert_raise ArgumentError, ~r/multiple plugins supply fact "xref"/, fn ->
      Project.assess(
        standard: conflicting,
        command: fn _, _, _ -> flunk("unexpected command") end
      )
    end
  end

  test "a focused check keeps transitive prerequisites in declaration order" do
    base = Config.standard!("project", [:compile, :format, :test, :credo])
    [compile, format, test, credo] = base.checks
    checks = [compile, format, %{test | requires: [compile.id]}, %{credo | requires: [test.id]}]
    focused = Config.focus!(%{base | checks: checks}, "credo")
    assert Enum.map(focused.checks, & &1.id) == [compile.id, test.id, credo.id]
  end

  test "from and except split a standard into parts that keep their prerequisites" do
    base = Config.standard!("project", [:compile, :format, :test, :xref, :credo])
    [compile, format, test, xref, credo] = base.checks

    standard = %{
      base
      | checks: [
          compile,
          format,
          %{test | requires: [compile.id]},
          %{xref | requires: [test.id]},
          %{credo | requires: [xref.id]}
        ]
    }

    ids = &Enum.map(&1.checks, fn check -> check.id end)
    # Transitive dependents join the part, and so does the shared prerequisite.
    assert ids.(Config.from!(standard, "test")) == [compile.id, test.id, xref.id, credo.id]
    assert ids.(Config.from!(standard, "format")) == [format.id]
    # Excluding test excludes what builds on it, never what it builds on.
    assert ids.(Config.except!(standard, ["test"])) == [compile.id, format.id]
    assert ids.(Config.except!(standard, ["format", "xref"])) == [compile.id, test.id]

    assert_raise Mix.Error, ~r/no checks/, fn ->
      Config.except!(standard, ["compile", "format"])
    end

    assert_raise Mix.Error, ~r/Unknown selector/, fn -> Config.except!(standard, ["docs"]) end
  end

  test "a plugin defined in the file loads again without a redefinition warning", %{path: path} do
    File.write!(path, """
    defmodule ConfigTest.InlinePlugin do
      @behaviour Plumbline.Plugin
      def check, do: Plumbline.Check.new!(:required, "inline", equals: 0)
      def command, do: Plumbline.Command.mix(~w(inline))
    end

    [:format, ConfigTest.InlinePlugin]
    """)

    warnings = capture_io(:stderr, fn -> for _ <- 1..2, do: assert("inline" in facts(path)) end)
    assert warnings == ""
    refute Code.get_compiler_option(:ignore_module_conflict)
  end

  defp facts(path), do: Enum.map(Config.load!(path).checks, & &1.fact)

  test "only compiled observations require compile and explicit late compilation fails fast" do
    standard =
      Config.standard!("project", [:public_api, {:package_rules, only: [:guides, :module_groups]}])

    for name <- ["public_api.missing", "public_api.changed", "package_rules.module_groups"] do
      focused = Config.focus!(standard, name)
      assert [%{fact: "compile"}, %{fact: ^name, requires: ["project.compile"]}] = focused.checks

      assessment =
        Project.assess(
          standard: focused,
          command: fn "mix", ["compile", "--warnings-as-errors"], _ -> {"broken", 1} end
        )

      assert [%{status: :drift}, %{status: :unknown, blocked_by: ["project.compile"]}] =
               assessment.results
    end

    assert [%{fact: "package_rules.guides", requires: []}] =
             Config.focus!(standard, "package_rules.guides").checks

    for selection <- [:public_api, {:package_rules, only: [:module_groups]}] do
      assert_raise ArgumentError, ~r/requires project.compile.*Move project.compile before/, fn ->
        Config.standard!("project", [selection, :compile])
      end
    end
  end

  test "invalid declarations and unreadable files cannot select the default", %{tmp_dir: dir} do
    assert_raise File.Error, fn -> Config.load!(dir) end

    for entries <- [
          [],
          ["compile"],
          [plumbline_default: [coverage: 100]],
          [:test_suite],
          [test_suite: [unit: [include: [42]]]],
          [behavior: [features: []]],
          [behavior: [requirements: [nil]]],
          [xref: [max_cycles: -1]]
        ] do
      assert_raise ArgumentError, fn -> Config.standard!("bad", entries) end
    end

    refute Config.local?(Plumbline.Check.new!(:required, "outside", min: 1))
  end
end
