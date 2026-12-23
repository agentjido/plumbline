defmodule Plumbline.PluginTest do
  use ExUnit.Case, async: true

  alias Plumbline.Contract.Spec
  alias Plumbline.Plan
  alias Plumbline.Plugin

  defmodule LegacyPack do
    def check, do: {:credo, :example, [Credo.Check.Warning.IoInspect]}
  end

  test "all built-ins implement the same behaviour" do
    commands = [
      :xref,
      :credo,
      :plumbline_credo,
      :doctor,
      :dialyzer,
      :coverage,
      :format,
      :compile,
      :unused_deps
    ]

    for name <- commands do
      plugin = Plumbline.Catalog.module(name)
      assert Plumbline.Catalog.key(plugin) == name
      assert Plugin in plugin.__info__(:attributes)[:behaviour]
      assert {[_ | _], _} = Plugin.resolve(name)
      assert Plugin.resolve(plugin) == Plugin.resolve(name)
    end
  end

  test "the plan keeps distinct IDs for identical commands and skips disabled checks" do
    spec = Spec.command({["plumbline.api.check"], "team check"})
    plan = [{Team.Lint, "team", spec}, {:format, "disabled", nil}, {Team.Other, "team", spec}]

    assert [
             %{id: "Team.Lint", provider: Team.Lint, spec: ^spec},
             %{id: "Team.Other", provider: Team.Other, spec: ^spec}
           ] = Plan.executions(plan)
  end

  test "malformed declarations fail before CI starts" do
    assert_raise Mix.Error, ~r/Invalid check/, fn -> Plugin.resolve(LegacyPack) end
  end
end
