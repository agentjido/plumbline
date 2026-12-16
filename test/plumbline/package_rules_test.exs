defmodule Plumbline.PackageRulesTest do
  use ExUnit.Case
  alias Plumbline.PackageRules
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

  test "opt-in check participates in Documented", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.write!(".plumbline.exs", "[package_rules: true]")
      plan = Plumbline.Plan.current()

      assert {:package_rules, _, %Plumbline.Plugin.Spec{args: ["plumbline.package_rules"]}} =
               List.keyfind(plan, :package_rules, 0)

      assert {:package_rules, _, {["plumbline.package_rules"], _}} =
               List.keyfind(Plumbline.Plan.public(plan), :package_rules, 0)

      report = Plumbline.Ladder.assess(plan, {:measured, ["plumbline.package_rules"], 95.0}, nil)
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
