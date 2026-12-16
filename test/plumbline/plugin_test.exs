defmodule Plumbline.PluginTest do
  use ExUnit.Case, async: true

  alias Plumbline.Contract.Spec
  alias Plumbline.Plugin
  alias Plumbline.Plugins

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
      assert Plugin in plugin.__info__(:attributes)[:behaviour]
      assert {[_ | _], _} = Plugin.resolve(name)
      assert Plugin.resolve(plugin) == Plugin.resolve(name)
    end
  end

  test "aliases and full module names do not duplicate baseline or optional checks" do
    assert Plumbline.checks([:xref, Plugins.Doctor, Plugins.Format, :format]) ==
             Plumbline.checks([:format])
  end

  test "preview and review keep the canonical baseline IDs" do
    preview = Plumbline.Plan.preview([:xref, Plugins.Xref, :doctor, Plugins.Doctor])

    assert Plumbline.review(fn _ -> 1 end, preview) ==
             ~w(xref credo plumbline_credo coverage doctor dialyzer)
  end

  test "review keeps distinct IDs for identical commands and skips disabled checks" do
    spec = Spec.command({["plumbline.api.check"], "team check"})
    plan = [{Team.Lint, "team", spec}, {:format, "disabled", nil}, {Team.Other, "team", spec}]

    assert Plumbline.review(fn ["plumbline.api.check"] -> 2 end, plan) == [
             "Team.Lint",
             "Team.Other"
           ]
  end

  test "malformed declarations fail before CI starts" do
    assert_raise Mix.Error, ~r/Invalid check/, fn -> Plumbline.checks([LegacyPack]) end
    assert_raise Mix.Error, ~r/Expected a list/, fn -> Plumbline.checks(:ex_slop) end
  end
end
