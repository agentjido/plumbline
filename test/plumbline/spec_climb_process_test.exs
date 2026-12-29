defmodule Plumbline.SpecClimbProcess do
  @moduledoc false
  import ExUnit.Assertions
  @support Path.expand("../support/spec_climb", __DIR__)

  # Run the fixture writer or a preview in a separate VM and decode its JSON report.
  def run(ctx, exe, name, opts \\ []) do
    out = Path.join(ctx.tmp_dir, name)

    args =
      if exe == "preview" do
        ~w(-S mix plumbline.llm --climb --spec number --agent)
      else
        Enum.concat(~w(-S mix run --no-compile --no-start), [
          @support <> "/writer.exs",
          out | opts
        ])
      end

    env = [
      {"ERL_LIBS", ctx.lib},
      {"FIXTURE_CLI", exe},
      {"MIX_ENV", "test"},
      {"MIX_BUILD_PATH", nil},
      {"MIX_DEPS_PATH", nil}
    ]

    {text, code} = System.cmd("elixir", args, env: env, cd: ctx.app, stderr_to_stdout: true)

    case JSON.decode(text |> String.trim() |> String.split("\n") |> List.last()) do
      {:ok, result} -> {code, result}
      _ -> flunk(text)
    end
  end

  def mix(ctx, args) do
    System.cmd("mix", args, cd: ctx.app, env: [{"ERL_LIBS", ctx.lib}], stderr_to_stdout: true)
  end
end

defmodule Plumbline.SpecClimbProcessTest do
  # Each test drives a separate VM with an explicit directory and environment.
  use ExUnit.Case, async: true
  alias Plumbline.Plugins.LLM.{Verification, Workspace}
  @moduletag :tmp_dir
  @moduletag timeout: 180_000
  import Plumbline.SpecClimbProcess
  setup {Plumbline.TestProject, :setup}

  test "naming a remote or performance provider cannot make it local" do
    for module <- [
          Plumbline.Plugins.HTTP,
          Plumbline.Plugins.GitHub.Repository,
          Plumbline.Performance
        ] do
      check = %{metadata: %{provider: {module, []}}}
      refute Plumbline.Config.local?(check, [inspect(module)])
    end
  end

  test "normal task previews and executes a plain project through Harness", ctx do
    assert {0, %{"harness_starts" => 0, "next" => %{"prompt" => text}}} =
             run(ctx, "preview", "preview")

    assert text =~ "Review numbers"
    assert {0, %{"scope_passed" => true, "harness_starts" => 1}} = run(ctx, "plain", "done")
    assert File.read!(ctx.app <> "/lib/tiny.ex") =~ "do: 0"
  end

  test "one failed edit exhausts the budget without promotion", ctx do
    {1, report} = run(ctx, "wrong", "limited", ["--limit", "1"])
    assert report["status"] == "budget_exhausted"
    assert report["harness_starts"] == 1
    assert report["accepted_tree"] == Workspace.tree(Workspace.source(ctx.app))
  end

  test "a successful focused rerun must include the previously failing cases" do
    row = %{"module" => "M", "name" => "test rule", "outcome" => "failed"}
    before = %{cases: [row]}

    assert [%{missing: [%{"name" => "test rule"}]}] =
             Verification.focus_errors(before, %{exit: 0, cases: []})

    assert [] ==
             Verification.focus_errors(before, %{exit: 0, cases: [%{row | "outcome" => "passed"}]})
  end

  test "a failed prerequisite blocks the writer prompt", ctx do
    File.write!(ctx.app <> "/test/keep_test.exs", """
    defmodule KeepTest do
      use ExUnit.Case
      test "broken prerequisite", do: flunk("failed before the climb")
    end
    """)

    assert {0, %{"harness_starts" => 0, "scope_passed" => false, "next" => nil}} =
             run(ctx, "preview", "blocked")
  end
end

defmodule Plumbline.SpecClimbProcessTest.StopTest do
  # Each writer failure runs as its own concurrent module.
  use ExUnit.Case,
    async: true,
    parameterize: [
      %{exe: "delete", reason: "protected_edit"},
      %{exe: "failed", reason: ~r/9/},
      %{exe: "invalid", reason: "invalid_output"},
      %{exe: "timeout", reason: ~r/timed_out/}
    ]

  import Plumbline.SpecClimbProcess
  alias Plumbline.Plugins.LLM.Workspace
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "a stopped writer preserves the accepted tree", ctx do
    {1, report} = run(ctx, ctx.exe, "negative")
    assert report["status"] == "stopped"
    assert report["accepted_tree"] == Workspace.tree(Workspace.source(ctx.app))
    assert [%{"reason" => reason}] = report["history"]
    if is_binary(ctx.reason), do: assert(reason == ctx.reason), else: assert(reason =~ ctx.reason)
  end
end

defmodule Plumbline.SpecClimbProcessTest.CounterexampleTest do
  use ExUnit.Case, async: true
  import Plumbline.SpecClimbProcess
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "a broken original, compile error or unrelated assertion cannot detect a change", ctx do
    command = ~w(plumbline.mutate --spec number --counterexample case.json)
    edit = %{file: "lib/tiny.ex", scenario: "One", before: "do: 0", after: "do: ("}
    File.write!(Path.join(ctx.app, "case.json"), JSON.encode!(edit))
    assert {output, 1} = mix(ctx, command)
    assert output =~ "original scenario must pass"

    path = Path.join(ctx.app, "test/plumbline/contracts/number/01.exs")
    proof = File.read!(path) |> String.replace("1 ==", "0 <=")
    File.write!(path, proof)
    assert {output, 1} = mix(ctx, command)
    assert output =~ "Missing assertion evidence"

    extra = " test \"another case\", do: assert(Tiny.value() == 0)\nend\n"
    File.write!(path, String.replace_suffix(proof, "end\n", extra))
    File.write!(Path.join(ctx.app, "case.json"), JSON.encode!(%{edit | after: "do: 1"}))
    assert {output, 1} = mix(ctx, command)
    assert output =~ "unrelated assertion"
  end
end

defmodule Plumbline.SpecClimbProcessTest.RegressionTest do
  use ExUnit.Case, async: true
  import Plumbline.SpecClimbProcess
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "a regression rolls back before the next attempt and reports the lost test", ctx do
    script = ~S"""
    writer = fn dir, prompt ->
      file = Path.join(dir, "lib/tiny.ex")
      true = File.read!(file) =~ "do: 0"
      value = if prompt =~ "lost_cases" and prompt =~ "test keep", do: "1", else: "1.0"
      File.write!(file, "defmodule Tiny do\n  def value, do: #{value}\nend\n")
      {:ok, %{exit: 0}}
    end
    Plumbline.Plugins.LLM.Climb.run([spec: "number", agent: true, limit: 2, live: "../retry"], writer)
    """

    {text, 0} = mix(ctx, ["run", "--no-start", "-e", script])
    result = text |> String.trim() |> String.split("\n") |> List.last() |> JSON.decode!()
    assert result["accepted_steps"] == 1
    assert [bad, good] = result["history"]
    assert bad["focus"]["exit"] == 0
    assert bad["decision"] == "rejected"
    assert good["decision"] == "accepted"
    assert good["from"] == bad["from"]
    assert good["tree"] == result["accepted_tree"]
  end
end
