defmodule Plumbline.ReportTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline, as: ReportTask
  alias Plumbline.Plan

  @moduletag :tmp_dir

  test "shows the baseline without running it", %{tmp_dir: dir} do
    report = report(dir)
    assert report =~ "Plumbline #{Mix.Project.config()[:version]}"
    assert report =~ "CI refs    none found"
    assert report =~ "API tests  0 · none · mix plumbline.api.generate MyModule"
    assert report =~ "no compile-connected cycles"
    assert report =~ ~r/off +format +no \.formatter.exs/
    assert report =~ ~r/on +ex_slop +10 Credo rules · direct dependency/
    assert report =~ ~r/on +compile +no compiler warnings/
    refute report =~ "project formatter and plugins"
    assert report =~ "strict"
    assert report =~ "100% module docs"
    assert report =~ "list unused filters"
    refute report =~ "passed"
  end

  test "a package without extra dependencies uses the baseline", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule BarePackage.MixProject do
      use Mix.Project
      def project, do: [app: :bare_package, version: "0.1.0", deps: []]
    end
    """)

    Mix.Project.in_project(:bare_package, dir, fn _ ->
      output = capture_io(fn -> ReportTask.run(["--report"]) end)
      assert output =~ ~r/off +ex_slop +no direct dependency/
      assert output =~ ~r/on +maintainability +#{length(Plumbline.Credo.rules())} Credo rule/

      assert Plumbline.credo_rules() == Enum.map(Plumbline.Credo.rules(), &{&1, exit_status: 1})

      File.write!(".plumbline.exs", "[maintainability: false]")
      assert Plumbline.credo_rules() == []
      assert {~w(credo --strict), "strict"} in Plumbline.checks()
    end)
  end

  test "reports overrides and workflow references without evaluating tool configs", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, ".doctor.exs"), "raise :unexpected")
    File.touch!(Path.join(dir, ".credo.exs"))
    workflows = Path.join(dir, ".github/workflows")
    File.mkdir_p!(workflows)
    File.write!(Path.join(workflows, "check.yaml"), "- run: mix plumbline.ci")

    File.write!(
      Path.join(workflows, "skip.yml"),
      "# mix plumbline.ci\n- run: mix plumbline.ci.extra"
    )

    report = report(dir)
    assert report =~ "check.yaml"
    refute report =~ "skip.yml"
    assert report =~ ".credo.exs"
    assert report =~ "project override (.doctor.exs)"
    refute report =~ "100%"
  end

  test "files activate checks without registration", %{tmp_dir: dir} do
    File.touch!(Path.join(dir, ".formatter.exs"))
    File.touch!(Path.join(dir, "mix.lock"))
    output = report(dir)
    assert output =~ ~r/on +format +project formatter and plugins · \.formatter.exs/
    assert output =~ ~r/on +unused_deps +no unused lock entries · mix.lock/
  end

  test "the report and CI apply the same overrides", %{tmp_dir: dir} do
    File.write!(Path.join(dir, ".plumbline.exs"), """
    [compile: false, format: true, xref: [max_cycles: 2], credo: [strict: false]]
    """)

    output = report(dir)
    assert output =~ ~r/off +compile +\.plumbline.exs/
    assert output =~ ~r/on +format .*\.plumbline.exs/
    assert output =~ "cycles <= 2"
    assert output =~ "project defaults"

    File.cd!(dir, fn ->
      assert [] ==
               Plumbline.review(fn args ->
                 send(self(), {:ran, args})
                 0
               end)
    end)

    assert_received {:ran, ~w(format --check-formatted)}

    assert_received {:ran,
                     ~w(xref graph --format cycles --label compile-connected --fail-above 2)}

    assert_received {:ran, ["credo"]}
    refute_received {:ran, ["compile" | _]}
  end

  test "Credo overrides can filter a pack or disable all rules", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", """
      [ex_slop: [enabled: true, exclude: [ExSlop.Check.Refactor.IdentityMap]]]
      """)

      assert {:ex_slop, _, {:credo, :ex_slop, rules}} = List.keyfind(Plan.current(), :ex_slop, 0)
      assert length(rules) == 9
      refute ExSlop.Check.Refactor.IdentityMap in rules

      File.write!(".plumbline.exs", "[credo: false, ex_slop: true]")
      assert {:ex_slop, "credo disabled", nil} in Plan.current()
      refute Enum.any?(Plumbline.checks(), fn {args, _} -> hd(args) == "credo" end)
    end)
  end

  test "unknown overrides and invalid thresholds fail clearly", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", "[credoo: false]")
      assert_raise Mix.Error, ~r/credoo/, &Plan.current/0
      File.write!(".plumbline.exs", "[xref: [max_cycles: -1]]")
      assert_raise Mix.Error, ~r/max_cycles/, &Plan.current/0
      File.write!(".plumbline.exs", "[xref: [enabled: nil]]")
      assert_raise Mix.Error, ~r/boolean/, &Plan.current/0
    end)
  end

  test "default and agent runs reassess while --report only reads", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", """
      [format: true, compile: false, unused_deps: false, xref: false,
       credo: false, coverage: false, doctor: false, dialyzer: false]
      """)

      File.write!(".formatter.exs", ~s([inputs: ["lib/*.ex"]]))
      File.mkdir_p!("lib")
      File.write!("lib/sample.ex", "x=1")
      assert capture_io(fn -> ReportTask.run([]) end) =~ "Failed     format"
      File.write!("lib/sample.ex", "x = 1\n")
      assert capture_io(fn -> ReportTask.run(["--report"]) end) =~ "unverified"
      json = capture_io(fn -> ReportTask.run(["--agent"]) end)
      assert %{"state" => "measured", "failures" => []} = JSON.decode!(json)
      assert capture_io(fn -> ReportTask.run(["--report", "--agent"]) end) == json
      assert capture_io(fn -> ReportTask.run(["--help"]) end) =~ "--report"
    end)
  end

  defp report(dir) do
    File.cd!(dir, fn -> capture_io(fn -> ReportTask.run(["--report"]) end) end)
  end

  test "documentation repairs remain attached to their own checks", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.write!(".plumbline.exs", "[inventory: true, package_rules: true]")
      Plumbline.EvidenceHelper.record(~w(plumbline.package_rules plumbline.inventory), 98)
      output = capture_io(fn -> ReportTask.run(["--report"]) end)
      refute output =~ "modules need work"
      assert output =~ ~r/Documented +Inspect .*plumbline\.package_rules.*plumbline\.inventory/
      assert output =~ "plumbline.credo"

      Plumbline.EvidenceHelper.record(~w(doctor plumbline.inventory), 98, [
        "Repair A.",
        "Repair B."
      ])

      mixed = capture_io(fn -> ReportTask.run(["--report"]) end)
      assert mixed =~ ~r/Documented +2 modules need work .*plumbline\.inventory/
      assert [first, second, inventory] = Plumbline.report().suggestions
      assert [first, second] == ["Documented · Repair A.", "Documented · Repair B."]
      assert inventory =~ "plumbline.inventory"
    end)
  end

  defmodule Links do
    @behaviour Plumbline.Plugin
    alias Plumbline.Plugin.{Observation, Spec}
    @impl true
    def plan(_, _) do
      {:ok,
       %Spec{
         args: ["compile", "--warnings-as-errors"],
         description: "Links",
         env: [{"DOC_MODE", "do-not-persist"}],
         output: :capture
       }}
    end

    @impl true
    def decode(_, _),
      do:
        {:ok,
         %Observation{
           metrics: %{links: 4},
           findings: [
             %{
               rule: "Links",
               message: "Broken link",
               repair: "Restore the target.",
               file: "docs/page.md",
               line: 4
             }
           ]
         }}
  end

  test "agent results keep independent IDs, metrics and repairs without environment or raw output",
       %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.write!(".plumbline.exs", "[plugins: [#{inspect(Links)}]]")
      File.write!("plumbline.lock", "plumbline 1\nthrough build\n")

      capture_io(fn ->
        report =
          Plumbline.Runner.run(Plan.current(), fn "mix", _, opts ->
            if Map.new(opts[:env])["DOC_MODE"],
              do: {"unfiltered", 7},
              else: {"| 97.0% | Total |", 0}
          end)

        assert report == Plumbline.report()
        refute inspect(report.plan, limit: :infinity) =~ "do-not-persist"
        assert report.failures == [inspect(Links)]
        assert report.advisories == []
        assert report.measured == :type_checked
        assert report.next == "Restore the target."
        assert {:error, _} = Plumbline.climb(propose: true)
      end)

      json = capture_io(fn -> ReportTask.run(["--report", "--agent"]) end)
      rows = JSON.decode!(json)["observations"]
      assert %{"exit_code" => 0} = rows["compile"]

      assert %{
               "exit_code" => 7,
               "metrics" => %{"links" => 4},
               "findings" => [%{"line" => 4, "rule" => "Links"}]
             } = rows[inspect(Links)]

      assert Plumbline.climb() =~ "Restore the target."
      refute json =~ "unfiltered"
      refute json =~ "do-not-persist"
      refute File.read!("cover/plumbline-run.json") =~ "do-not-persist"
    end)
  end

  test "a diagnostic without a repair uses the standard action" do
    diagnostic = %{exit_code: 1, findings: [%{"message" => "No result."}]}

    assert Plumbline.Repairs.actions_for(diagnostic, "Run the check again.", nil) == [
             "Run the check again."
           ]
  end
end
