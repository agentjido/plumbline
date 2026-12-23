defmodule Plumbline.ProjectTest do
  use ExUnit.Case, async: true

  alias Plumbline.{Assessment, Check, Command, Project, Standard}
  alias Plumbline.Plugins.Mix.{Compile, Format, Test}

  defmodule OtherCompiler do
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: Check.new!("other", "compile", equals: 0)
    @impl true
    def command, do: Command.mix(~w(compile --force))
  end

  defmodule Readiness do
    @behaviour Plumbline.Plugin
    @impl true
    def check do
      [
        Check.new!(:required, "ready", equals: true),
        Check.new!(:required, "probe", equals: true, requires: ["ready"])
      ]
    end

    @impl true
    def observe(keys, opts), do: opts[:reader].(keys)
  end

  test "a plugin's own prerequisite gates later reads by the same observer" do
    reader = fn ["ready"] ->
      {%{"ready" => true}, evidence: %{"ready" => %{status: :partial}}}
    end

    result = Project.assess(plugins: [Readiness], reader: reader)
    assert [%{reason: :incomplete_evidence}, %{blocked_by: ["project.ready"]}] = result.results

    reader = fn [key] ->
      send(self(), {:read, key})
      {%{key => true}, []}
    end

    assert Assessment.met?(Project.assess(plugins: [Readiness], reader: reader))
    assert_received {:read, first}
    assert first == "ready"
    assert_received {:read, "probe"}
    refute_received {:read, _}
  end

  test "only met prerequisites allow later commands and independent checks still run" do
    build = [
      Compile,
      %{Format.check() | requires: ["compile"]},
      %{Test.check() | requires: ["format"]},
      :unused_deps
    ]

    standard = Project.standard!("p", build)

    for failed <- [{"warning", 1}, {:error, :timeout}] do
      command = fn
        "mix", ["compile" | _], _ -> failed
        "mix", ["deps.unlock" | _], _ -> {"", 0}
        _, args, _ -> flunk("ran blocked command #{inspect(args)}")
      end

      result = Project.assess(standard: standard, command: command)

      assert [_, %{blocked_by: ["p.compile"]}, %{blocked_by: ["p.format"]}, %{status: :met}] =
               result.results

      assert [%{id: "p.compile"}] = Assessment.climb(result)
    end

    ok = fn "mix", [name | _], _ ->
      send(self(), {:ran, name})
      TestHelper.output({"", 0})
    end

    assert Assessment.met?(Project.assess(standard: standard, command: ok))

    for name <- ~w(compile format test deps.unlock) do
      assert_received {:ran, task}
      assert task == name
    end

    refute_received {:ran, _}
  end

  test "a blocked check cannot consume a shared reading or suppress an independent use" do
    blocked = Check.new!("blocked", "format", equals: 0, requires: ["compile"])
    standard = Project.standard!("p", [Compile, blocked, Format])

    command = fn "mix", [task | _], _ ->
      send(self(), {:run, task})
      {"", if(task == "compile", do: 1, else: 0)}
    end

    result = Project.assess(standard: standard, command: command)
    assert [_, %{blocked_by: ["p.compile"], evidence: %{}}, %{status: :met}] = result.results
    assert_received {:run, "format"}
    refute_received {:run, "format"}
  end

  test "a nested standard retains its chosen compiler and shares one reading" do
    build = Project.standard!("build", [OtherCompiler])
    release = Standard.new!("release", [Check.new!("ready", "compile", equals: 0), build])

    command = fn "mix", args, _ ->
      send(self(), {:compile, args})
      {"", 0}
    end

    result = Project.assess(standard: release, command: command)
    assert_received {:compile, ["compile", "--force"]}
    refute_received {:compile, _}
    assert [%{id: "release.ready"}, %{id: "release.build.other"}] = result.results
    assert Assessment.met?(result)
  end

  test "conflicting providers in nested standards or explicit plugins stop before launch" do
    command = fn _, _, _ -> flunk("unexpected command") end
    build = Project.standard!("build", [Format, OtherCompiler])
    release = Project.standard!("release", [build, Compile])

    assert_raise ArgumentError, ~r/multiple plugins supply fact "compile"/, fn ->
      Project.assess(standard: release, command: command)
    end

    assert_raise ArgumentError, ~r/conflicting provider/, fn ->
      Project.assess(standard: build, plugins: [Format, Compile], command: command)
    end
  end

  test "unexpected executor errors retain their original reason and stack" do
    Project.assess(plugins: [Compile], command: &broken_executor/3)
    flunk("expected an executor error")
  catch
    :error, {:unexpected, :bug} ->
      assert [{__MODULE__, :broken_executor, 3, _} | _] = __STACKTRACE__
  end

  defp broken_executor(_, _, _), do: :erlang.error({:unexpected, :bug})

  test "compose groups in order and run a shared command once in the caller" do
    build = Project.standard!("build", [Compile, Format])
    suite = Project.standard!("suite", [Test, Compile])
    release = Standard.new!("release", [suite, build])
    caller = self()

    command = fn "mix", args, opts ->
      assert self() == caller
      send(caller, {:ran, args, opts[:env]})

      case hd(args) do
        "compile" -> {"compiler warning", 1}
        "test" -> TestHelper.output({"", 0})
        _ -> {"", 0}
      end
    end

    result = Project.assess(standard: release, command: command, env: :dev)

    for {expected_args, expected_env} <- [
          {Test.command().args, "test"},
          {~w(compile --warnings-as-errors), "dev"},
          {~w(format --check-formatted), "dev"}
        ] do
      assert_received {:ran, args, env}
      assert args == expected_args
      assert env == [{"MIX_ENV", expected_env}]
    end

    refute_received {:ran, _, _}

    assert [
             %{id: "release.suite.test", status: :met},
             %{id: "release.suite.compile", status: :drift},
             %{id: "release.build.compile", status: :drift},
             %{id: "release.build.format", status: :met}
           ] = result.results

    assert result.errors == %{}
  end

  test "resolve all fact producers before launching even the first command" do
    command = fn _, _, _ -> flunk("unexpected command") end

    assert_raise ArgumentError, ~r/multiple plugins supply fact "compile"/, fn ->
      Project.assess(plugins: [Format, Compile, OtherCompiler], command: command)
    end

    standard = Project.standard!("missing", [Format, Check.new!("ready", "up", equals: true)])

    assert_raise ArgumentError, ~r/no plugin supplies fact "up"/, fn ->
      Project.assess(standard: standard, command: command)
    end
  end

  test "missing executables and timeouts leave readings unknown and later checks run" do
    command = fn
      "mix", ["compile" | _], _ -> :erlang.error(:enoent)
      "mix", ["format" | _], _ -> {:error, :timeout}
      "mix", ["test", "--formatter" | _], _ -> TestHelper.output({"", 0})
    end

    result = Project.assess(plugins: [Compile, Format, Test], command: command)
    assert result.errors == %{"compile" => :launch_failed, "format" => :timeout}
    refute Assessment.passed?(result)
    assert [compile, format, %{status: :met}] = result.results

    for row <- [compile, format] do
      assert %{actual: nil, status: :unknown, reason: :collection_error, action: :blocked} = row
    end
  end
end
