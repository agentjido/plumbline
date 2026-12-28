defmodule Plumbline.VerificationTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO
  alias Plumbline.Plugins.LLM.Climb
  alias Plumbline.Plugins.Mutation.Counterexample
  alias Plumbline.TestProject

  @moduletag timeout: 180_000
  @proof "test/plumbline/contracts/number/01.exs"

  test "a local observer uses the candidate even when the host already loaded the original" do
    TestProject.within(fn ->
      replace("test/keep_test.exs", "is_integer", "is_number")

      File.write!(".plumbline.exs", """
      unless Code.ensure_loaded?(Number.Observer) do
        defmodule Number.Observer do
          def check, do: Plumbline.Check.new!(:required, "integer", equals: true)
          def observe(["integer"], _), do: {%{"integer" => is_integer(Tiny.value())}, []}
        end
      end
      [:test, :behavior, Number.Observer]
      """)

      File.write!(
        "test/plumbline/specs/number.json",
        JSON.encode!(%{local_providers: ["Number.Observer"]})
      )

      preview = run_mix(~w(plumbline.llm --climb --spec number --agent))
      assert preview["remaining"] == ["project.behavior.scenario_number_one"]
      assert preview["harness_starts"] == 0

      report =
        run_mix([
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
    end)
  end

  test "setup and cleanup failures cannot detect a counterexample" do
    TestProject.within(fn ->
      replace("lib/tiny.ex", "do: 0", "do: 1")
      change("do: 1", "do: 0")

      for callback <- ["assert Tiny.value() > 0", "on_exit(fn -> assert Tiny.value() > 0 end)"] do
        File.write!(@proof, """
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

        assert_raise ArgumentError, ~r/Missing assertion evidence/, fn ->
          Counterexample.run!("number", "case.json")
        end
      end

      File.write!(@proof, """
      defmodule ValueTest do
        use Plumbline.BehaviorCase
        defp check_value(value), do: assert(value == 1)
        scenario "Number", "One" do
          check_value(Tiny.value())
        end
      end
      """)

      assert %{status: :detected, assertion_line: 5} = Counterexample.run!("number", "case.json")
    end)
  end

  test "the counterexample points to the assertion inside a loop" do
    TestProject.within(fn ->
      replace("lib/tiny.ex", "do: 0", "do: 1")
      change("do: 1", "do: 0")

      File.write!(@proof, """
      defmodule ValueTest do
        use Plumbline.BehaviorCase
        scenario "Number", "One" do
          for expected <- [1, 1.0] do
            assert Tiny.value() == expected
          end
        end
      end
      """)

      assert %{status: :detected, assertion_line: 5} = Counterexample.run!("number", "case.json")
    end)
  end

  test "retry feedback preserves the operand order when the call is on the left" do
    TestProject.within(fn ->
      replace(@proof, "1 == Tiny.value()", "Tiny.value() == 1")

      writer = fn dir, prompt ->
        "Feedback " <> data =
          Enum.find(String.split(prompt, "\n"), &String.starts_with?(&1, "Feedback "))

        value =
          case JSON.decode!(data) do
            [] ->
              "2"

            [failure | _] ->
              assert %{"left" => "2", "right" => "1", "assertion" => "assert Tiny.value() == 1"} =
                       failure

              refute Map.has_key?(failure, "observed")
              refute Map.has_key?(failure, "expected")
              "1"
          end

        File.write!(
          Path.join(dir, "lib/tiny.ex"),
          "defmodule Tiny do\n  def value, do: #{value}\nend\n"
        )

        {:ok, %{exit: 0}}
      end

      output =
        capture_io(fn ->
          Climb.run([spec: "number", live: "../retry", agent: true, limit: 2], writer)
        end)

      assert %{"project_passed" => true, "attempts" => 2} = JSON.decode!(output)
    end)
  end

  test "counterexamples keep a precompiled sibling path dependency available" do
    TestProject.within(fn ->
      File.mkdir_p!("../pair/lib")

      File.write!("../pair/mix.exs", """
      defmodule Pair.MixProject do
        use Mix.Project
        def project, do: [app: :pair, version: "0.1.0"]
      end
      """)

      File.write!("../pair/lib/pair.ex", "defmodule Pair do\n  def one, do: 1\nend\n")

      replace(
        "mix.exs",
        "app: :tiny,",
        ~s|app: :tiny, deps: [{:pair, "~> 0.1", path: "../pair"}],|
      )

      replace("lib/tiny.ex", "do: 0", "do: Pair.one()")
      change("Pair.one()", "2")
      assert {_, 0} = System.cmd("mix", ["test"], stderr_to_stdout: true)

      assert %{"status" => "detected", "verified_original" => true} =
               run_mix(~w(plumbline.mutate --agent --spec number --counterexample case.json))

      assert File.read!("mix.exs") =~ "../pair"
      assert File.read!("../pair/lib/pair.ex") =~ "def one, do: 1"
      refute File.exists?("../pair/_build")
    end)
  end

  defp change(from, to) do
    File.write!(
      "case.json",
      JSON.encode!(%{scenario: "One", file: "lib/tiny.ex", before: from, after: to})
    )
  end

  defp replace(path, from, to), do: File.write!(path, String.replace(File.read!(path), from, to))

  defp run_mix(args) do
    {text, exit} = System.cmd("mix", args, stderr_to_stdout: true)
    assert exit == 0, text
    text |> String.trim() |> String.split("\n") |> List.last() |> JSON.decode!()
  end
end
