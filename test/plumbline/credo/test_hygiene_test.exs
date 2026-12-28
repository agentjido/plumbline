defmodule Plumbline.Credo.TestHygieneTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Config, Project}

  alias Plumbline.Credo.{
    NoGlobalEnvInAsyncTests,
    NoProcessSleepInTests,
    PreferSupervisedProcesses
  }

  setup_all do
    {:ok, _} = Application.ensure_all_started(:credo)
    :ok
  end

  test "only direct writes in explicit async cases affect the environment rule" do
    source = """
    defmodule First do
      use ExUnit.Case, async: true
      setup do
        Application.put_env(:demo, :flag, 1)
        System.put_env("FLAG", "yes")
        on_exit(fn -> System.delete_env("FLAG") end)
        Application.delete_env(:demo, :flag)
        Application.get_env(:demo, :flag)
        quote do: System.put_env("FLAG", "quoted")
      end
      defmodule Serial do
        use ExUnit.Case
        def restore, do: Application.delete_env(:demo, :flag)
      end
    end
    defmodule Last do
      use ExUnit.Case, async: false
      def restore, do: System.delete_env("FLAG")
    end
    """

    assert issues(NoGlobalEnvInAsyncTests, source) == [
             {4, "Application.put_env"},
             {5, "System.put_env"},
             {6, "System.delete_env"},
             {7, "Application.delete_env"}
           ]
  end

  test "waits and liveness probes have separate actions" do
    source = """
    Process.sleep(10)
    :timer.sleep(10)
    Process.alive?(pid)
    assert_receive :ready
    quote do: Process.sleep(1)
    """

    assert issues(NoProcessSleepInTests, source) == [
             {1, "Process.sleep"},
             {2, ":timer.sleep"},
             {3, "Process.alive?"}
           ]

    assert issues(NoProcessSleepInTests, source, "lib/server.ex") == []
  end

  test "direct OTP starts are distinguished from supervised children" do
    source = """
    GenServer.start_link(Server, [])
    Agent.start(fn -> 1 end)
    Task.start_link(fn -> :ok end)
    Supervisor.start_link([])
    DynamicSupervisor.start_link([])
    start_supervised!(Server)
    start_supervised(Server)
    Supervisor.start([])
    :other.sleep(10)
    Other.start_link([])
    """

    assert issues(PreferSupervisedProcesses, source) == [
             {1, "GenServer.start_link"},
             {2, "Agent.start"},
             {3, "Task.start_link"},
             {4, "Supervisor.start_link"},
             {5, "DynamicSupervisor.start_link"}
           ]
  end

  test "the alternative configuration replaces only the overlapping LexCredo rules" do
    {%{configs: [default]}, _} =
      Code.eval_file("lib/plumbline/plugins/mix/plumbline_credo.exs")

    {%{configs: [enabled]}, _} = Code.eval_file("lib/plumbline/plugins/mix/test_hygiene.exs")
    rules = fn config -> Enum.map(config.checks.enabled, &elem(&1, 0)) end

    assert rules.(enabled) -- rules.(default) == [
             NoGlobalEnvInAsyncTests,
             NoProcessSleepInTests,
             PreferSupervisedProcesses
           ]

    assert rules.(default) -- rules.(enabled) == [
             LexCredo.Check.Warning.NoProcessSleepInTests,
             LexCredo.Check.Warning.UseStartSupervised
           ]
  end

  test "curated Credo checks run only when requested and use the selected configuration" do
    for {declarations, config} <- [
          {[:jido, :plumbline_credo], "plumbline_credo.exs"},
          {[jido: [test_hygiene: true]], "test_hygiene.exs"}
        ] do
      standard = Project.standard!("project", declarations) |> Config.focus!("plumbline_credo")

      command = fn "mix", args, _ ->
        assert ["credo", "--strict", "--format", "json", "--config-file", path] = args
        assert Path.basename(path) == config
        {~s({"issues":[]}), 0}
      end

      assert [%{status: :met}] =
               Project.assess(standard: standard, command: command).results
    end

    assert_raise ArgumentError, fn -> Project.standard!("project", jido: [test_hygiene: :bad]) end
  end

  defp issues(rule, source, path \\ "test/demo_test.exs") do
    file = Credo.SourceFile.parse(source, path)

    for issue <- rule.run(file, []) do
      assert issue.filename == path
      assert issue.message =~ ~r/^(Run this case|Wait for|Use )/
      {issue.line_no, issue.trigger}
    end
  end
end
