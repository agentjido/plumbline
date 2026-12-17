defmodule PlumblineTest do
  use ExUnit.Case, async: true

  defmodule ExamplePlugin do
    @behaviour Plumbline.Plugin

    @impl true
    def check, do: {~w(example.check --strict), "example standard"}
  end

  defmodule RecursivePlugin do
    def check, do: {["plumbline.ci"], "run again"}
  end

  test "all project checks run even after the extra Credo pass fails" do
    failures =
      Plumbline.review(fn args ->
        send(self(), {:check, args})
        if hd(args) == "doctor", do: 0, else: 1
      end)

    assert failures ==
             ~w(compile format deps.unlock xref credo plumbline_credo coverage plumbline.package_rules dialyzer Plumbline.Plugins.TestSuite api obligations)

    assert_received {:check, ["credo", "--strict", "--format", "oneline", "--config-file", path]}
    assert path == Application.app_dir(:plumbline, "priv/credo.exs")

    assert_received {:check,
                     ~w(xref graph --format cycles --label compile-connected --fail-above 0)}

    assert_received {:check, ["credo", "--strict"]}
    assert_received {:check, ["doctor", "--config-file", config, "--raise", "--failed"]}
    assert File.regular?(config)
    assert_received {:check, ["dialyzer", "--list-unused-filters"]}
    assert_received {:check, ["plumbline.package_rules"]}

    assert_received {:check,
                     ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All" | files]}

    assert "test/plumbline/plugins/test_suite_test.exs" in files
    assert_received {:check, ["plumbline.step", "obligations", "[]"]}
  end

  test "the review succeeds when every check passes" do
    assert Plumbline.review(fn _ -> 0 end) == []
  end

  test "project plugins add checks once and leave the baseline intact" do
    baseline = Plumbline.checks([])
    assert length(baseline) == 6

    plugins = [:format, :compile, :unused_deps, ExamplePlugin, :format]

    assert [
             {~w(format --check-formatted), _},
             {~w(compile --warnings-as-errors), _},
             {~w(deps.unlock --check-unused), _},
             {~w(example.check --strict), "example standard"} | ^baseline
           ] = Plumbline.checks(plugins)
  end

  test "a missing plugin cannot silently remove a check" do
    assert_raise Mix.Error, ~r/Unknown Plumbline plugin/, fn ->
      Plumbline.checks([:missing])
    end
  end

  test "plugins cannot invoke the CI task directly" do
    assert_raise Mix.Error, ~r/Invalid check/, fn ->
      Plumbline.checks([RecursivePlugin])
    end
  end
end
