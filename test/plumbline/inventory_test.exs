defmodule Plumbline.InventoryTest do
  use ExUnit.Case
  alias Plumbline.Plugins.Inventory
  @moduletag :tmp_dir

  test "component deletion and duplicate ownership are visible", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      opts = %{"components" => ["Demo"]}
      assert ["component_map" <> _] = Inventory.assess(opts, nil)
      row = "| [`Demo`](demo.md) | owns values |\n"
      File.write!("components.md", row)
      assert ["component_entry" <> _] = Inventory.assess(opts, nil)
      File.write!("demo.md", "# Demo")
      assert Inventory.assess(opts, nil) == []
      File.write!("components.md", row <> row)
      assert ["component_duplicate Demo"] = Inventory.assess(opts, nil)
      File.write!("components.md", String.replace(row, "Demo", "Other"))
      assert ["component_missing Demo"] = Inventory.assess(opts, nil)
    end)
  end

  test "usage rules must have content and ship when an allowlist is given", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      assert ["inventory" <> _] = Inventory.assess(%{}, nil)
      File.write!("usage-rules.md", "# Rules\n## Start\n")
      assert ["usage-rules.md missing populated section"] = Inventory.assess(%{}, nil)
      File.write!("usage-rules.md", "# Rules\n## Start\nUse Demo.")
      assert ["usage-rules.md absent" <> _] = Inventory.assess(%{}, ["lib"])
      assert [] = Inventory.assess(%{}, ["*.md"])
    end)
  end

  test "tags count, comments do not", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/perf")
      File.write!("test/perf/demo_test.exs", "# @tag :load\n@moduletag :bench")

      assert ["load missing performance suite"] =
               Inventory.assess(%{"load" => true, "bench" => true}, nil)

      File.write!("test/perf/demo_test.exs", "@tag :load")
      File.mkdir_p!("test/bench")
      File.touch!("test/bench/demo_bench.exs")
      assert ["bench missing performance suite"] = Inventory.assess(%{"bench" => true}, nil)
      File.write!("test/bench/demo_bench.exs", "Benchee.run(%{})")
      assert [] = Inventory.assess(%{"load" => true, "bench" => true}, nil)
    end)
  end

  test "require a named module in a Covenant file with an obligation", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/contracts")
      opts = %{"covenants" => ["Demo"]}
      path = "test/contracts/demo.obligations.md"
      body = "---\nmodules:\n  - Demo\n---\n### demo.I1\n"
      File.write!(path, body)
      assert ["covenant_missing Demo"] = Inventory.assess(opts, nil)
      File.write!(path, body <> "- **must:** Return a value.")
      assert [] = Inventory.assess(opts, nil)
    end)
  end

  test "read every module or reject the whole list", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/contracts")
      path = "test/contracts/demo.obligations.md"

      write = fn header ->
        File.write!(path, "---\n#{header}\n---\n### demo.I1\n- **must:** Return a value.")
        Inventory.obligations([])
      end

      for header <- [
            "modules: [Demo, Demo.Price, Demo]",
            "modules:\r\n  - Demo\r\n  - Demo.Price"
          ] do
        assert {_, %{"demo.I1" => %{modules: ["Demo", "Demo.Price"]}}, []} = write.(header)
      end

      for header <- [
            "modules: [Demo, ]",
            "modules: [Demo, false]",
            "modules:\n  - Demo\n  invalid",
            "modules: [Demo]\nmodules: [Other]"
          ] do
        assert {_, _, [_]} = write.(header)
      end
    end)
  end

  test "configured task uses the same settings as the plan", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(
        ".plumbline.exs",
        "[inventory: [enabled: true, components: [\"Demo\"], usage_rules: true]]"
      )

      {:inventory, _, spec} = List.keyfind(Plumbline.Plan.current(), :inventory, 0)
      assert %{"components" => ["Demo"], "usage_rules" => true, "bench" => false} = spec.settings
      assert ["plumbline.inventory", json] = spec.args
      assert JSON.decode!(json) == spec.settings

      assert_raise Mix.Error, ~r/component_map/, fn -> Mix.Tasks.Plumbline.Inventory.run([]) end
      assert_raise Mix.Error, fn -> Inventory.check(load: :bad) end
      assert_raise Mix.Error, fn -> Inventory.check(components: [123]) end
    end)
  end
end
