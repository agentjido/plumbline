# Each module drives Mix in separate VMs with an explicit directory and
# environment, so the slow verification runs can overlap.
defmodule Plumbline.VerificationTest.Project do
  @moduledoc false
  import ExUnit.Assertions

  @proof "test/plumbline/contracts/number/01.exs"
  def proof, do: @proof

  def write(ctx, path, data), do: File.write!(Path.join(ctx.app, path), data)

  def replace(ctx, path, from, to) do
    path = Path.join(ctx.app, path)
    File.write!(path, String.replace(File.read!(path), from, to))
  end

  def change(ctx, from, to) do
    edit = %{scenario: "One", file: "lib/tiny.ex", before: from, after: to}
    write(ctx, "case.json", JSON.encode!(edit))
  end

  def mix(ctx, args) do
    System.cmd("mix", args, cd: ctx.app, env: [{"ERL_LIBS", ctx.lib}], stderr_to_stdout: true)
  end

  def run_mix(ctx, args) do
    {text, exit} = mix(ctx, args)
    assert exit == 0, text
    text |> String.trim() |> String.split("\n") |> List.last() |> JSON.decode!()
  end

  @counterexample ~w(plumbline.mutate --agent --spec number --counterexample case.json)
  def counterexample(ctx), do: mix(ctx, @counterexample)
  def counterexample!(ctx), do: run_mix(ctx, @counterexample)
end

defmodule Plumbline.VerificationTest.ObserverTest do
  use ExUnit.Case, async: true
  import Plumbline.VerificationTest.Project
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "a local observer uses the candidate even when the host already loaded the original",
       ctx do
    replace(ctx, "test/keep_test.exs", "is_integer", "is_number")

    write(ctx, ".plumbline.exs", """
    unless Code.ensure_loaded?(Number.Observer) do
      defmodule Number.Observer do
        def check, do: Plumbline.Check.new!(:required, "integer", equals: true)
        def observe(["integer"], _), do: {%{"integer" => is_integer(Tiny.value())}, []}
      end
    end
    [:test, :behavior, Number.Observer]
    """)

    write(
      ctx,
      "test/plumbline/specs/number.json",
      JSON.encode!(%{local_providers: ["Number.Observer"]})
    )

    preview = run_mix(ctx, ~w(plumbline.llm --climb --spec number --agent))
    assert preview["remaining"] == ["project.behavior.scenario_number_one"]
    assert preview["harness_starts"] == 0

    report =
      run_mix(ctx, [
        "run",
        "--no-start",
        "-e",
        ~S"""
        0 = Tiny.value()
        writer = fn dir, prompt ->
          path = Path.join(dir, "lib/tiny.ex")
          true = File.read!(path) =~ "do: 0"
          value = if prompt =~ "lost_checks", do: "1", else: "1.0"
          File.write!(path, "defmodule Tiny do\n  def value, do: #{value}\nend\n")
          {:ok, %{exit: 0}}
        end
        Plumbline.Plugins.LLM.Climb.run([spec: "number", live: "../run", agent: true, limit: 2], writer)
        0 = Tiny.value()
        """
      ])

    assert [bad, good] = report["history"]
    assert [%{"left" => "1", "right" => "0"}] = bad["before"]["errors"]
    assert bad["decision"] == "rejected"
    assert bad["errors"] == [%{"lost_checks" => ["project.integer"]}]
    assert good["from"] == bad["from"]
    assert good["decision"] == "accepted"
    assert report["project_passed"]
  end
end

defmodule Plumbline.VerificationTest.RetryTest do
  use ExUnit.Case, async: true
  import Plumbline.VerificationTest.Project
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "retry feedback preserves the operand order when the call is on the left", ctx do
    replace(ctx, proof(), "1 == Tiny.value()", "Tiny.value() == 1")

    # The writer records each feedback line, so the test can check it here.
    report =
      run_mix(ctx, [
        "run",
        "--no-start",
        "-e",
        ~S"""
        feedback = Path.expand("../feedback")
        writer = fn dir, prompt ->
          "Feedback " <> data =
            Enum.find(String.split(prompt, "\n"), &String.starts_with?(&1, "Feedback "))

          File.write!(feedback, data <> "\n", [:append])
          value = if JSON.decode!(data) == [], do: "2", else: "1"
          File.write!(Path.join(dir, "lib/tiny.ex"), "defmodule Tiny do\n  def value, do: #{value}\nend\n")
          {:ok, %{exit: 0}}
        end
        Plumbline.Plugins.LLM.Climb.run([spec: "number", live: "../retry", agent: true, limit: 2], writer)
        """
      ])

    assert %{"project_passed" => true, "attempts" => 2} = report

    assert [[], [failure | _]] =
             Path.join(ctx.tmp_dir, "feedback")
             |> File.read!()
             |> String.split("\n", trim: true)
             |> Enum.map(&JSON.decode!/1)

    assert %{"left" => "2", "right" => "1", "assertion" => "assert Tiny.value() == 1"} = failure
    refute Map.has_key?(failure, "observed")
    refute Map.has_key?(failure, "expected")
  end
end

defmodule Plumbline.VerificationTest.CounterexampleTest do
  use ExUnit.Case, async: true
  import Plumbline.VerificationTest.Project
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "setup and cleanup failures cannot detect a counterexample", ctx do
    replace(ctx, "lib/tiny.ex", "do: 0", "do: 1")
    change(ctx, "do: 1", "do: 0")

    for callback <- ["assert Tiny.value() > 0", "on_exit(fn -> assert Tiny.value() > 0 end)"] do
      write(ctx, proof(), """
      defmodule ValueTest do
        use Plumbline.BehaviorCase
        setup do
          #{callback}
          :ok
        end
        scenario "Number", "One" do
          assert 0 <= Tiny.value()
        end
      end
      """)

      assert {output, 1} = counterexample(ctx)
      assert output =~ "Missing assertion evidence"
    end

    write(ctx, proof(), """
    defmodule ValueTest do
      use Plumbline.BehaviorCase
      defp check_value(value), do: assert(value == 1)
      scenario "Number", "One" do
        check_value(Tiny.value())
      end
    end
    """)

    assert %{"status" => "detected", "assertion_line" => 5} = counterexample!(ctx)
  end
end

defmodule Plumbline.VerificationTest.LoopTest do
  use ExUnit.Case, async: true
  import Plumbline.VerificationTest.Project
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "the counterexample points to the assertion inside a loop", ctx do
    replace(ctx, "lib/tiny.ex", "do: 0", "do: 1")
    change(ctx, "do: 1", "do: 0")

    write(ctx, proof(), """
    defmodule ValueTest do
      use Plumbline.BehaviorCase
      scenario "Number", "One" do
        for expected <- [1, 1.0] do
          assert Tiny.value() == expected
        end
      end
    end
    """)

    assert %{"status" => "detected", "assertion_line" => 5} = counterexample!(ctx)
  end
end

defmodule Plumbline.VerificationTest.DependencyTest do
  use ExUnit.Case, async: true
  import Plumbline.VerificationTest.Project
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "counterexamples keep a precompiled sibling path dependency available", ctx do
    pair = Path.join(ctx.tmp_dir, "pair")
    File.mkdir_p!(Path.join(pair, "lib"))

    File.write!(Path.join(pair, "mix.exs"), """
    defmodule Pair.MixProject do
      use Mix.Project
      def project, do: [app: :pair, version: "0.1.0"]
    end
    """)

    File.write!(Path.join(pair, "lib/pair.ex"), "defmodule Pair do\n  def one, do: 1\nend\n")

    replace(
      ctx,
      "mix.exs",
      "app: :tiny,",
      ~s|app: :tiny, deps: [{:pair, "~> 0.1", path: "../pair"}],|
    )

    replace(ctx, "lib/tiny.ex", "do: 0", "do: Pair.one()")
    change(ctx, "Pair.one()", "2")
    assert {_, 0} = mix(ctx, ["test"])

    assert %{"status" => "detected", "verified_original" => true} =
             counterexample!(ctx)

    assert File.read!(Path.join(ctx.app, "mix.exs")) =~ "../pair"
    assert File.read!(Path.join(pair, "lib/pair.ex")) =~ "def one, do: 1"
    refute File.exists?(Path.join(pair, "_build"))
  end
end
