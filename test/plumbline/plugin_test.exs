defmodule Plumbline.PluginTest do
  use ExUnit.Case, async: true

  alias Credo.Check.Warning.IoInspect
  alias Plumbline.Credo.Check.Refactor.MaxFileLength
  alias Plumbline.Plugin
  alias Plumbline.Plugins

  defmodule LocalRules do
    @behaviour Plumbline.Plugin

    @impl true
    def check, do: {:credo, :credo, [IoInspect, IoInspect]}
  end

  defmodule MissingRules do
    @behaviour Plumbline.Plugin

    @impl true
    def check, do: {:credo, :example, [Example.MissingRule]}
  end

  defmodule EmptyRules do
    def check, do: {:credo, :example, []}
  end

  test "all built-ins implement the same behaviour" do
    commands = [
      :xref,
      :credo,
      :maintainability,
      :doctor,
      :dialyzer,
      :coverage,
      :format,
      :compile,
      :unused_deps
    ]

    for name <- commands ++ Plugin.credo_packages() do
      plugin = Plugin.module(name)
      assert Plugin in plugin.__info__(:attributes)[:behaviour]
      assert plugin.check() == Plugin.resolve(name)
    end
  end

  test "Plumbline runs all 28 published checks from its six direct Credo packages" do
    {local, rules} = Enum.split(Plumbline.credo_rules(), length(Plumbline.Credo.rules()))
    assert [{MaxFileLength, exit_status: 1} | _] = local
    assert Keyword.keys(local) == Plumbline.Credo.rules()
    assert length(rules) == 28

    assert MapSet.new(Keyword.keys(rules), &Application.get_application/1) ==
             MapSet.new(Plugin.credo_packages())
  end

  test "aliases and full module names do not duplicate baseline or optional checks" do
    assert Plumbline.checks([:xref, Plugins.Doctor, Plugins.Format, :format]) ==
             Plumbline.checks([:format])
  end

  test "preview and review keep the canonical baseline IDs" do
    preview = Plumbline.Plan.preview([:xref, Plugins.Xref, :doctor, Plugins.Doctor])

    assert Plumbline.review(fn _ -> 1 end, preview) ==
             ~w(credo.extra xref credo coverage doctor dialyzer)
  end

  test "review accepts a caller-supplied command tuple and ignores disabled entries" do
    commands = [{Team.Lint, "team", {["lint"], "check project"}}, {:format, "disabled", nil}]
    assert Plumbline.review(fn ["lint"] -> 2 end, commands) == ["Team.Lint"]
  end

  test "packs share a single strict command without replacing the host's Credo run" do
    label = "maintainability (#{length(Plumbline.Credo.rules())})"
    [{_, ^label} | baseline] = Plumbline.checks([])

    assert [{args, policy} | ^baseline] =
             Plumbline.checks([:ex_slop, :oeditus_credo, Plugins.ExSlop])

    assert ["credo", "--strict", "--format", "oneline", "--config-file", path] = args
    assert File.regular?(path)
    assert Plumbline.name(args) == "credo.extra"
    assert Plumbline.name(hd(baseline) |> elem(0)) == "xref"

    assert Plumbline.rules_for(Plumbline.Plan.preview([])) ==
             Enum.map(Plumbline.Credo.rules(), &{&1, exit_status: 1})

    assert Plumbline.name([
             "credo",
             "--strict",
             "--format",
             "oneline",
             "--config-file",
             "team.exs"
           ]) == "credo"

    assert policy == "ex_slop (10), oeditus_credo (5), #{label}"
  end

  test "a project can supply Credo checks without a registry entry" do
    assert Plumbline.credo_rules([]) == Enum.map(Plumbline.Credo.rules(), &{&1, exit_status: 1})

    assert Plumbline.credo_rules([LocalRules]) == [
             {IoInspect, exit_status: 1} | Plumbline.credo_rules([])
           ]
  end

  test "the optional Credo pass rejects missing rules and names their package" do
    assert_raise Mix.Error, ~r/Missing Credo check .*:example/, fn ->
      Plumbline.credo_rules([MissingRules])
    end
  end

  test "malformed declarations fail before CI starts" do
    assert_raise Mix.Error, ~r/Invalid check/, fn -> Plumbline.checks([EmptyRules]) end
    assert_raise Mix.Error, ~r/Expected a list/, fn -> Plumbline.checks(:ex_slop) end
  end
end
