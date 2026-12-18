defmodule Plumbline.LockBoundaryTest do
  use ExUnit.Case

  alias Plumbline.Behavior.Scenarios
  alias Plumbline.Plugins.Obligations

  @proof Path.expand("../fixtures/bdd/lock_boundary.exs.txt", __DIR__)
  @case_id "plumbline.lock.N1/read_only"

  @tag :tmp_dir
  test "a proposed lock boundary has an executable proof in a separate project", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/plumbline/behavior")
      File.mkdir_p!("test/contracts/features")
      File.cp!(@proof, "test/plumbline/behavior/lock_test.exs")

      File.write!("mix.exs", """
      defmodule LockFixture.MixProject do
        use Mix.Project
        def project, do: [app: :lock_fixture, version: "0.1.0"]
      end
      """)

      helper = """
      Code.prepend_path(#{inspect(Application.app_dir(:plumbline, "ebin"))})
      Code.prepend_path(#{inspect(Application.app_dir(:dialyxir, "ebin"))})
      ExUnit.start()
      """

      File.write!("test/test_helper.exs", [Code.format_string!(helper), "\n"])

      File.write!("test/plumbline/standard.exs", """
      [
        %Plumbline.Standard.Requirement{
          id: "plumbline.lock.N1",
          boundary: "Plumbline.ci/0, Plumbline.report/0 and Plumbline.climb/0",
          must_not: "attempt to write the approved lock",
          reason: "Only a maintainer can request a lock update.",
          cases: %{"read_only" => "No direct write or rename to the lock."}
        }
      ]
      """)

      File.write!("test/contracts/features/lock.feature", """
      @covers:plumbline.lock.N1
      Feature: Keep lock updates separate from assessment
        @scenario:read_only
        Scenario: Inspect a project with a lock
          Given a project has an approved lock
          When a maintainer runs assessment, report and climb
          Then no command attempts to write the lock
      """)

      scope = Obligations.resolve([])

      assert %{status: :pass, scenarios: [row]} =
               Scenarios.run(scope, [scenario: @case_id], &run/3)

      assert row["id"] == @case_id
      assert row["steps"] =~ "Then no command attempts to write the lock"
    end)
  end

  # Show the child assertion on failure, in addition to the machine-readable events.
  defp run("mix", args, opts) do
    opts = Keyword.update!(opts, :env, &([{"MIX_BUILD_PATH", nil}, {"MIX_EXS", nil}] ++ &1))
    {output, code} = System.cmd("mix", args ++ ["--formatter", "ExUnit.CLIFormatter"], opts)
    assert code == 0, output
    {output, code}
  end
end
