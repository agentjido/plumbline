defmodule PlumblineTest do
  use ExUnit.Case, async: true

  alias Plumbline.Plan
  alias Plumbline.Plugin

  defmodule RecursivePlugin do
    def check, do: {["plumbline.ci"], "run again"}
  end

  test "the project plan binds each check to its command in policy order" do
    checks = Plan.executions(Plan.current())

    assert Enum.map(checks, & &1.id) ==
             ~w(compile format deps.unlock xref credo plumbline_credo coverage doctor plumbline.package_rules dialyzer Plumbline.Plugins.TestSuite api obligations)

    commands = Map.new(checks, &{&1.id, &1.spec.args})
    assert commands["format"] == ~w(format --check-formatted)
    assert commands["compile"] == ~w(compile --warnings-as-errors)
    assert commands["deps.unlock"] == ~w(deps.unlock --check-unused)

    assert commands["xref"] ==
             ~w(xref graph --format cycles --label compile-connected --fail-above 0)

    assert commands["credo"] == ~w(credo --strict)

    assert ["credo", "--strict", "--format", "oneline", "--config-file", path] =
             commands["plumbline_credo"]

    assert path == Application.app_dir(:plumbline, "priv/credo.exs")
    assert commands["coverage"] == ~w(plumbline.coverage 90)
    assert ["doctor", "--config-file", config, "--raise", "--failed"] = commands["doctor"]
    assert File.regular?(config)
    assert commands["dialyzer"] == ~w(dialyzer --list-unused-filters)
    assert commands["plumbline.package_rules"] == ["plumbline.package_rules"]

    assert ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All" | files] =
             commands["Plumbline.Plugins.TestSuite"]

    assert "test/plumbline/plugins/test_suite_test.exs" in files
    assert ["plumbline.api.check", _ | _] = commands["api"]
    assert commands["obligations"] == ["plumbline.step", "obligations", "[]"]
  end

  test "a missing plugin cannot silently remove a check" do
    assert_raise Mix.Error, ~r/Unknown Plumbline plugin/, fn ->
      Plugin.resolve(:missing)
    end
  end

  test "plugins cannot invoke the CI task directly" do
    assert_raise Mix.Error, ~r/Invalid check/, fn ->
      Plugin.resolve(RecursivePlugin)
    end
  end
end
