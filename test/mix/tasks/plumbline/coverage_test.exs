defmodule Mix.Tasks.Plumbline.CoverageTest do
  use ExUnit.Case
  alias Mix.Tasks.Plumbline.Coverage

  test "Mix receives the selected threshold only for the isolated test run" do
    original = Mix.Project.config()[:test_coverage]

    assert :ok ==
             Coverage.run(["92.5"], fn "test", ["--cover", "--seed", "0" | filters] ->
               exclusions = Enum.chunk_every(filters, 2)

               assert ["--exclude", "plumbline_api:test/plumbline/api/plumbline_test.exs"] in exclusions

               refute ["--exclude", "plumbline_api:test/plumbline/ladder_test.exs"] in exclusions
               opts = Mix.Project.config()[:test_coverage]
               assert opts[:summary] == [threshold: 92.5]
               assert opts[:tool] == Coverage
               assert opts[:plumbline] == {original, Mix.Tasks.Test.Coverage}
               assert opts[:export] == nil
             end)

    assert Mix.Project.config()[:test_coverage] == original
  end

  @tag :tmp_dir
  test "an ordinary package runs the full coverage suite", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      assert :ok == Coverage.run(["90"], fn "test", ["--cover", "--seed", "0"] -> :ok end)
    end)
  end

  test "reject malformed arguments" do
    assert_raise Mix.Error, ~r/Invalid coverage/, fn -> Coverage.run(["101"]) end
    assert_raise Mix.Error, ~r/through mix plumbline.ci/, fn -> Coverage.run([]) end
  end

  test "saved coverage evidence includes the worker revision" do
    revisions = Plumbline.Catalog.revisions(Plumbline.Plan.current())
    assert {Coverage, Coverage.module_info(:md5)} in revisions
    refute Keyword.has_key?(Plumbline.Catalog.revisions([{:coverage, "off", nil}]), Coverage)
  end

  @tag :tmp_dir
  test "preserve the host tool and threshold while measuring against our own", %{tmp_dir: dir} do
    verify_host(dir, test_coverage: [tool: HostTool, summary: [threshold: 40]])
  end

  @tag :tmp_dir
  test "a nested run starts with the host's absent configuration", %{tmp_dir: dir} do
    verify_host(dir, [])
  end

  @tag :tmp_dir
  test "report the ExUnit failure when the coverage threshold also fails", %{tmp_dir: dir} do
    verify_host(dir, [])

    File.write!(Path.join(dir, "test/broken_test.exs"), """
    defmodule BrokenTest do
      use ExUnit.Case
      test "failure", do: flunk("expected failure")
    end
    """)

    {output, status} =
      System.cmd("mix", ["plumbline.coverage", "94"],
        cd: dir,
        env: [{"ERL_LIBS", Path.dirname(Application.app_dir(:plumbline))}, {"MIX_ENV", "test"}],
        stderr_to_stdout: true
      )

    assert status != 0
    assert output =~ "50.00%", output
    assert output =~ "PLUMBLINE_TEST_FAILURES 1", output
  end

  defp verify_host(dir, config) do
    File.mkdir_p!(Path.join(dir, "lib"))
    File.mkdir_p!(Path.join(dir, "test"))

    File.write!(Path.join(dir, "mix.exs"), """
    defmodule Host.MixProject do
      use Mix.Project
      def project do
        [app: :host, version: "0.1.0", prune_code_paths: false] ++ #{inspect(config)}
      end
    end
    """)

    File.write!(Path.join(dir, "lib/host.ex"), """
    defmodule Host do
      def covered, do: :ok
      def missed, do: :error
    end
    """)

    File.write!(Path.join(dir, "test/test_helper.exs"), "ExUnit.start()")

    File.write!(Path.join(dir, "test/host_test.exs"), """
    defmodule HostTest do
      use ExUnit.Case
      test "coverage policy" do
        assert Host.covered() == :ok
        expected = #{inspect(config[:test_coverage])}
        assert Mix.Project.config()[:test_coverage] == expected
        Mix.Tasks.Plumbline.Coverage.run(["92"], fn "test", _args ->
          opts = Mix.Project.config()[:test_coverage]
          assert opts[:plumbline] == {expected, Mix.Tasks.Test.Coverage}
          assert opts[:summary] == [threshold: 92.0]
        end)
        assert Mix.Project.config()[:test_coverage] == expected
      end
    end
    """)

    for args <- [[], ["--detail"]] do
      {output, status} =
        System.cmd("mix", ["plumbline.coverage", "94" | args],
          cd: dir,
          env: [{"ERL_LIBS", Path.dirname(Application.app_dir(:plumbline))}, {"MIX_ENV", "test"}],
          stderr_to_stdout: true
        )

      assert output =~ "Result: 1 passed", output
      assert status == 3
      assert output =~ "50.00%"
      assert output =~ "94.00%"
      assert String.contains?(output, "PLUMBLINE_COVERAGE ") == (args != [])
    end
  end
end
