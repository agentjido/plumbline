defmodule Mix.Tasks.Plumbline.InitTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Init
  alias Plumbline.EvidenceHelper
  alias Plumbline.Lock

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!(".formatter.exs")
    File.touch!("mix.lock")
    File.mkdir_p!("test/plumbline")
    :ok
  end

  test "a fresh install gives the agent a read-only interview without stdin" do
    before = File.ls!() |> Enum.sort()
    output = interview()
    assert output =~ "coverage threshold 90%"
    assert output =~ "Measured   unmeasured"
    assert output =~ "Offer a baseline"
    assert output =~ "one question at a time and wait"
    assert output =~ "Stop on correction or deferral"
    assert output =~ "plan only (no writes)"
    assert output =~ "mix plumbline.init --check-coverage N"
    assert output =~ "mix plumbline --only coverage --agent"
    assert File.ls!() |> Enum.sort() == before
    refute File.exists?(Lock.path())
  end

  test "use the first repair from climb and discard it when evidence goes stale" do
    EvidenceHelper.record(~w(format credo), 93.5)
    saved = File.read!("cover/plumbline-run.json")
    output = interview()
    assert output =~ Plumbline.Report.preview(Plumbline.Runner.report(), 1)
    assert output =~ "93.5% coverage"
    assert output =~ "Offer the first repair"
    refute output =~ "mix credo --strict"
    File.touch!(".doctor.exs")
    stale = interview()
    assert stale =~ "Measured   stale"
    refute stale =~ "93.5%"
    refute stale =~ "Run mix format"
    assert File.read!("cover/plumbline-run.json") == saved
  end

  test "do not repeat a completed repair or offer to replace an approved floor" do
    EvidenceHelper.record([], 96.7)
    assert interview() =~ "Do not invent a defect"
    assert {:ok, lock} = Plumbline.Lock.propose(Plumbline.Runner.report(), :tested)
    File.write!(Lock.path(), lock)
    output = interview()
    assert output =~ "Keep the protected 96% floor"
    refute output =~ "merge [coverage:"
    File.write!(".plumbline.exs", "[coverage: [threshold: 97]]")
    changed = interview()
    assert changed =~ "stop for maintainer review"
    refute changed =~ "implement and verify"
    assert File.read!(Lock.path()) == lock
  end

  test "check the chosen setting independently of the measured percentage" do
    EvidenceHelper.record([], 94)

    assert_raise Mix.Error,
                 ~r/Expected coverage threshold 94%, found coverage threshold 90%/,
                 fn ->
                   Init.run(["--check-coverage", "94"])
                 end

    settings = "[coverage: [threshold: 94.5], doctor: false]"
    File.write!(".plumbline.exs", settings)
    assert interview() =~ "coverage threshold 94.5%"

    assert capture_io(fn -> Init.run(["--check-coverage", "94.5"]) end) =~
             "Verified coverage threshold 94.5%. Coverage was not measured."

    assert File.read!(".plumbline.exs") == settings
  end

  test "show the ExCoveralls setting separately from the Plumbline threshold" do
    config = ~s({"coverage_options":{"minimum_coverage":70.5}})
    File.write!("coveralls.json", config)
    output = interview()
    assert output =~ "coverage threshold 90%"
    assert output =~ "ExCoveralls minimum of 70.5%"
    assert output =~ "Measured   unmeasured"
    assert output =~ "Offer 90%, 95%, or a custom increase."
    assert File.read!("coveralls.json") == config

    assert_raise Mix.Error, ~r/found coverage threshold 90%/, fn ->
      Init.run(["--check-coverage", "70.5"])
    end
  end

  test "ignore unreadable or invalid ExCoveralls numbers in the interview" do
    for config <- [
          "{",
          "{}",
          ~s({"coverage_options":{"minimum_coverage":101}}),
          ~s({"coverage_options":{"minimum_coverage":"70"}})
        ] do
      File.write!("coveralls.json", config)
      refute interview() =~ "ExCoveralls"
    end
  end

  test "a disabled check never counts as a selected percentage" do
    File.write!(".plumbline.exs", "[coverage: false]")
    output = interview()
    assert output =~ "Skip the percentage question"
    refute output =~ "--check-coverage"

    assert_raise Mix.Error, ~r/coverage disabled/, fn ->
      Init.run(["--check-coverage", "90"])
    end
  end

  test "never offer a lower target or ask to increase 100 percent" do
    File.write!(".plumbline.exs", "[coverage: [threshold: 98]]")
    assert interview() =~ "Offer 98%, or a custom increase."
    File.write!(".plumbline.exs", "[coverage: [threshold: 100.0]]")
    output = interview()
    assert output =~ "Keep 100% coverage."
    refute output =~ "custom increase"
    refute output =~ "merge [coverage:"
  end

  test "a changed protected contract stops the interview before edits" do
    for contract <- ["api", "behavior"] do
      lock = "plumbline 1\nthrough build\n#{contract} #{String.duplicate("A", 64)}\n"
      File.write!(Lock.path(), lock)
      output = interview()
      assert output =~ "changed contract and stop for review"
      refute output =~ "implement and verify"
      assert File.read!(Lock.path()) == lock
    end
  end

  test "reject unsupported commands and invalid percentages" do
    for value <- ["-1", "101", "90%", ""] do
      assert_raise Mix.Error, ~r/Usage/, fn -> Init.run(["--check-coverage", value]) end
    end

    assert_raise Mix.Error, ~r/Usage/, fn -> Init.run(["--write"]) end
  end

  defp interview, do: capture_io(fn -> Init.run([]) end)
end
