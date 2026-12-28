defmodule Plumbline.Contracts.Verification.ScenarioPreserveALocalCheckTest do
  use Plumbline.BehaviorCase, async: false
  alias Plumbline.Plugins.LLM.Climb
  import ExUnit.CaptureIO

  @moduletag timeout: 180_000

  scenario "Verify a change", "Preserve a local check" do
    Plumbline.TestProject.within(fn ->
      File.mkdir!("checks")

      File.write!("checks/check.exs", """
      defmodule Number.IntegerCheck do
        def check, do: Plumbline.Check.new!(:required, "integer", equals: 0)
        def command, do: Plumbline.Command.mix(["run", "--no-start", "checks/verify.exs"], :prod)
      end
      """)

      File.write!("checks/verify.exs", """
      unless Mix.env() == :prod and is_integer(Tiny.value()), do: System.halt(1)
      """)

      File.write!(".plumbline.exs", """
      unless Code.ensure_loaded?(Number.IntegerCheck), do: Code.require_file("checks/check.exs", __DIR__)
      [:test, :behavior, Number.IntegerCheck]
      """)

      File.write!(
        "test/keep_test.exs",
        String.replace(File.read!("test/keep_test.exs"), "is_integer", "is_number")
      )

      settings = %{verify: ["checks"], local_providers: ["Number.IntegerCheck"]}
      File.write!("test/plumbline/specs/number.json", JSON.encode!(settings))

      writer = fn dir, prompt ->
        file = Path.join(dir, "lib/tiny.ex")
        assert File.read!(file) =~ "do: 0"
        refute prompt =~ "checks/verify.exs"
        value = if prompt =~ "lost_checks", do: "1", else: "1.0"
        File.write!(file, "defmodule Tiny do\n  def value, do: #{value}\nend\n")
        {:ok, %{exit: 0}}
      end

      output =
        capture_io(fn ->
          Climb.run(
            [spec: "number", live: "../run", agent: true, limit: 2],
            writer
          )
        end)

      report = JSON.decode!(output)
      assert report["project_passed"]
      assert [bad, good] = report["history"]
      assert bad["focus"]["exit"] == 0
      assert bad["errors"] == [%{"lost_checks" => ["project.integer"]}]
      assert bad["decision"] == "rejected"
      assert good["from"] == bad["from"]
      assert good["decision"] == "accepted"
    end)
  end
end
