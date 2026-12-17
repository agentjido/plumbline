defmodule Plumbline.Plugins.CovenantMutationsTest do
  use ExUnit.Case

  alias Mix.Tasks.Plumbline.Climb
  import ExUnit.CaptureIO

  @moduletag :tmp_dir
  @path "tmp/covenant/mutate/demo.band/kill_matrix.json"
  @matrix %{
    "component" => "demo.band",
    "fail_fast" => false,
    "summary" => %{
      "partial" => 0,
      "mutants" => 5,
      "killed" => 2,
      "survived" => 1,
      "timeouts" => 1,
      "invalid" => 1
    },
    "survivors" => [
      %{"sort" => nil, "verdict" => "timeout", "at" => "slow", "mutation" => "slow"},
      %{
        "sort" => nil,
        "verdict" => "survived",
        "at" => "lib/band.ex:2:24",
        "mutation" => "<= to <"
      }
    ],
    "obligations" => %{"demo.band.I1" => %{"killed" => 2}, "demo.band.I2" => %{"killed" => 0}}
  }

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.mkdir_p!(Path.dirname(@path))
    File.write!(".plumbline.exs", "[covenant: true]")
    :ok
  end

  test "climb reads saved reports without changing repairs or the assessment" do
    before = Plumbline.report()
    refute Plumbline.climb() =~ "Covenant mutations"
    refute Plumbline.climb() =~ "mix covenant.mutate"
    write(@matrix)
    text = capture_io(fn -> Climb.run(["--limit", "1"]) end)
    assert text == Plumbline.climb(limit: 1) <> "\n"
    assert text =~ "revision unverified"
    assert text =~ "2 killed, 1 survived, 1 timed out, 1 invalid"
    assert text =~ ~s(No kills credited to "demo.band.I2")
    assert text =~ "lib/band.ex:2:24"
    refute text =~ "slow"
    assert before == Plumbline.report()
    File.write!(".plumbline.exs", "[covenant: false]")
    refute Plumbline.climb() =~ "Covenant mutations"
  end

  test "partial runs and invalid reports cannot supply credit" do
    for extra <- [%{"selection" => %{}}, %{"fail_fast" => true}] do
      write(Map.merge(@matrix, extra))
      assert Plumbline.climb() =~ "limited run"
      refute Plumbline.climb() =~ "demo.band.I2"
    end

    for matrix <- [
          nil,
          %{},
          %{@matrix | "component" => "other"},
          put_in(@matrix, ["summary", "killed"], -1),
          %{@matrix | "survivors" => []},
          %{@matrix | "obligations" => %{"bad" => nil}}
        ] do
      write(matrix)
      assert Plumbline.climb() =~ "invalid matrix"
    end

    File.write!(@path, "{")
    assert Plumbline.climb() =~ "invalid matrix"
  end

  defp write(matrix), do: File.write!(@path, JSON.encode!(matrix))
end
