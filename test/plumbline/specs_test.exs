defmodule Plumbline.SpecsTest do
  use ExUnit.Case
  alias Plumbline.Config
  alias Plumbline.Plugins.LLM.Specs

  for {name, count} <- [
        {"assessment", 3},
        {"climb", 3},
        {"prompts", 4},
        {"ratchet", 3},
        {"verification", 3}
      ] do
    test "#{name} binds the Markdown, required scenarios and active proofs in order" do
      spec = Specs.load!(unquote(name), Config.load!())
      assert map_size(spec.scenarios) == unquote(count)

      for {_id, item} <- spec.scenarios do
        assert item.file == item.active
        ast = item.file |> File.read!() |> Code.string_to_quoted!()

        titles =
          for {:scenario, _, [feature, scenario, _]} <- Macro.prewalker(ast),
              do: %{"feature" => feature, "scenario" => scenario}

        assert titles == [item.selection.tags]
      end
    end
  end
end
