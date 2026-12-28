defmodule Plumbline.Contracts.Verification.ScenarioLimitTheWriterInputTest do
  use Plumbline.BehaviorCase, async: false
  alias Mix.Tasks.Plumbline.Llm
  alias Plumbline.Plugins.LLM.Climb
  import ExUnit.CaptureIO

  @moduletag timeout: 180_000

  scenario "Verify a change", "Limit the writer input" do
    Plumbline.TestProject.within(fn ->
      File.write!("lib/large.ex", "# " <> String.duplicate("private", 40_000))
      File.write!("test/plumbline/specs/number.json", JSON.encode!(%{writer: ["lib/tiny.ex"]}))

      output =
        capture_io(fn -> Llm.run(~w(--climb --spec number --agent)) end)

      request = JSON.decode!(output)["next"]
      assert request["allowed"] == ["lib/tiny.ex"]
      assert request["prompt"] =~ "Review numbers"
      assert request["prompt"] =~ "assert 1 == Tiny.value()"
      assert request["prompt"] =~ "def value, do: 0"
      refute request["prompt"] =~ "private"
      assert request["input_bytes"] == byte_size(request["prompt"])

      writer = fn dir, _prompt ->
        assert File.read!(Path.join(dir, "lib/large.ex")) == File.read!("lib/large.ex")
        File.write!(Path.join(dir, "lib/large.ex"), "# changed")
        {:ok, %{exit: 0}}
      end

      blocked =
        capture_io(fn ->
          assert catch_exit(
                   Climb.run(
                     [spec: "number", live: "../blocked", agent: true],
                     writer
                   )
                 ) == {:shutdown, 1}
        end)

      assert [%{"reason" => "protected_edit"}] = JSON.decode!(blocked)["history"]
    end)
  end
end
