defmodule Plumbline.Contracts.Verification.ScenarioDetectAKnownWrongResultTest do
  use Plumbline.BehaviorCase, async: false
  alias Mix.Tasks.Plumbline.Mutate
  import ExUnit.CaptureIO

  @moduletag timeout: 180_000

  scenario "Verify a change", "Detect a known wrong result" do
    Plumbline.TestProject.within(fn ->
      file = "test/plumbline/contracts/number/01.exs"
      strong = File.read!(file)
      source = "defmodule Tiny do\n  def value, do: 1\nend\n"
      File.write!("lib/tiny.ex", source)
      File.write!(file, String.replace(strong, "1 ==", "0 <="))
      edit = %{scenario: "One", file: "lib/tiny.ex", before: "do: 1", after: "do: 0"}
      File.write!("case.json", JSON.encode!(edit))
      args = ~w(--spec number --counterexample case.json --agent)

      weak =
        capture_io(fn ->
          assert catch_exit(Mutate.run(args)) == {:shutdown, 1}
        end)

      assert %{"status" => "survived", "verified_original" => true} = JSON.decode!(weak)
      File.write!(file, strong)
      result = capture_io(fn -> Mutate.run(args) end)

      assert %{"status" => "detected", "verified_original" => true, "assertion_line" => 4} =
               JSON.decode!(result)

      assert File.read!("lib/tiny.ex") == source
      assert File.read!(file) == strong
      refute File.exists?("test/plumbline/contracts/number/01_test.exs")
    end)
  end
end
