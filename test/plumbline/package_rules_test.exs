defmodule Plumbline.PackageRulesTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Api.Check
  alias Mix.Tasks.Plumbline.PackageRules, as: PackageTask
  alias Plumbline.Plan
  alias Plumbline.Plugins.PackageRules

  @moduletag :tmp_dir

  test "groups, guide inventory and example placement", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      modules = [{Demo.Program, %{}}, {Demo.Adapter, %{}}]
      File.mkdir_p!("guides")
      File.mkdir_p!("examples")
      File.write!("guides/start.md", "Start")
      File.write!("examples/demo.exs", "raise :never_run")

      assert ["example_index" <> _, "groups_for_modules" <> _, "guide_unlisted" <> _] =
               PackageRules.assess([], modules)

      File.touch!("examples/README.md")

      docs = [
        groups_for_modules: [Programs: [Demo.Program], Adapters: ~r/Adapter$/],
        extras: [{"guides/start.md", [title: "Start"]}],
        groups_for_extras: [Start: ~r/start/]
      ]

      assert PackageRules.assess(docs, modules) == []
      overlap = Keyword.update!(docs, :groups_for_modules, &([All: ~r/Demo/] ++ &1))
      assert PackageRules.assess(overlap, modules) == []

      assert ["groups_for_modules Demo.Other unmatched"] =
               PackageRules.assess(docs, [{Demo.Other, %{}}])

      assert ["groups_for_extras" <> _] =
               PackageRules.assess(Keyword.delete(docs, :groups_for_extras), modules)

      File.mkdir_p!("lib/examples")
      File.touch!("lib/examples/demo.exs")
      File.rm!("guides/start.md")
      assert ["example_in_lib" <> _, "extra_missing" <> _] = PackageRules.assess(docs, modules)
    end)
  end

  test "the package task filters compiled modules and checks the host guide list", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule DocsFixture.MixProject do
      use Mix.Project
      def project, do: [app: :docs_fixture, version: "0.1.0", docs: &docs/0]
      def docs, do: [
        groups_for_modules: [Core: [Plumbline.Plan]],
        extras: ["guides/start.md"],
        groups_for_extras: [Start: fn _ -> true end]
      ]
    end
    """)

    Mix.Project.in_project(:docs_fixture, dir, fn _ ->
      output = Mix.Project.compile_path()
      assert String.starts_with?(Path.expand(output), Path.expand(dir) <> "/")
      File.mkdir_p!(output)

      # Use the current public plan and a hidden Mix task as the fixture's inventory.
      for mod <- [Plan, Check] do
        {^mod, beam, _} = :code.get_object_code(mod)
        File.write!(Path.join(output, "#{mod}.beam"), beam)
      end

      assert_raise Mix.Error, ~r/extra_missing guides\/start.md/, fn -> PackageTask.run([]) end
      File.mkdir_p!("guides")
      File.write!("guides/start.md", "# Start")
      assert capture_io(fn -> PackageTask.run([]) end) =~ "Package structure passed."
    end)
  end

  test "opt-in check participates in Documented", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.write!(".plumbline.exs", "[package_rules: true]")
      plan = Plan.current()

      assert {:package_rules, _, %Plumbline.Contract.Spec{args: ["plumbline.package_rules"]}} =
               List.keyfind(plan, :package_rules, 0)

      assert {["plumbline.package_rules"], _} =
               List.keyfind(Plumbline.checks(), ["plumbline.package_rules"], 0)

      report = Plumbline.EvidenceHelper.assess(plan, ["plumbline.package_rules"], 95.0)
      assert report.measured == :tested
      assert report.next =~ "mix plumbline.package_rules"
    end)
  end

  test "numbered lessons accept local or mirrored tests", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      lesson = "examples/01_demo/01_01_start"
      File.mkdir_p!(lesson)
      assert ["lesson_readme" <> _, "lesson_test" <> _] = PackageRules.assess([], [])
      File.touch!(Path.join(lesson, "README.md"))
      File.touch!("examples/README.md")
      assert ["lesson_command" <> _, "lesson_test" <> _] = PackageRules.assess([], [])
      File.write!(Path.join(lesson, "README.md"), "mix test.examples")

      for root <- [lesson, Path.join("test", lesson)] do
        File.mkdir_p!(root)
        path = Path.join(root, "demo_test.exs")
        File.touch!(path)
        assert PackageRules.assess([], []) == []
        File.rm!(path)
      end
    end)
  end
end
