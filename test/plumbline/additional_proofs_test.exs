defmodule Plumbline.AdditionalProofsTest do
  use ExUnit.Case

  alias Plumbline.Behavior
  alias Plumbline.Behavior.Scenarios
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugins.Obligations

  @moduletag :tmp_dir
  @primary "test/plumbline/behavior/signal_test.exs"
  @extra "test/contracts/strength/signal_test.exs"
  @case "signals.I1/accepted"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.mkdir_p!(Path.dirname(@primary))
    File.mkdir_p!(Path.dirname(@extra))
    File.touch!(@primary)

    File.write!("test/plumbline/behavior/signal.feature", """
    @obligation:signals.I1
    Feature: Retain a signal
      @scenario:accepted
      Scenario: Accept a signal
        Given an authenticated request
        When a worker stores the signal
        Then the signal retains its original body
    """)

    :ok
  end

  defp event(file, id, status \\ "pass") do
    %{
      "file" => file,
      "id" => id,
      "name" => id,
      "line" => 7,
      "status" => status,
      "obligation" => "signals.I1",
      "scenario" => "accepted"
    }
  end

  defp observe(rows) do
    File.touch!(@extra)
    scope = Obligations.resolve([])
    result = Obligations.proofs(scope, rows)
    {scope, Scenarios.rows(scope, result), result.findings}
  end

  test "the same rule can gain assertions with independent lock protection" do
    before = Lock.policy(Plan.current(), :build)
    behavior = Behavior.contracts(nil)
    {scope, [row], []} = observe([event(@primary, "main"), event(@extra, "extra")])
    assert row["id"] == @case
    assert row["test_id"] == "main"
    assert [%{"test_id" => "extra", "file" => @extra, "status" => "pass"}] = row["additional"]
    assert Scenarios.valid?(scope, [row], 0)
    refute Scenarios.valid?(scope, [Map.delete(row, "additional")], 0)

    refute Scenarios.valid?(
             scope,
             [put_in(row, ["additional", Access.at(0), "file"], @primary)],
             0
           )

    refute Scenarios.valid?(
             scope,
             [put_in(row, ["additional", Access.at(0), "status"], "skip")],
             0
           )

    refute Scenarios.valid?(scope, [Map.put(row, "additional", nil)], 0)
    assert Behavior.contracts(nil) == behavior
    candidate = Lock.policy(Plan.current(), :build)
    assert Lock.changes(%{policy: before}, candidate) == []
    assert Lock.changes(%{policy: candidate}, before) == ["Missing contract " <> @extra]
  end

  test "a passing additional assertion never supplies the primary or offsets a gap" do
    extra = event(@extra, "extra")
    main = event(@primary, "main")

    for {rows, status} <- [
          {[extra], "missing"},
          {[extra, main, event(@primary, "another")], "duplicate"},
          {[extra, %{main | "status" => "skip"}], "skip"},
          {[main, %{extra | "status" => "excluded"}], "excluded"},
          {[main, %{extra | "status" => "fail"}], "unverified"},
          {[main, Map.merge(extra, %{"status" => "fail", "failure" => "assertion"})], "fail"}
        ] do
      {scope, [row], [problem]} = observe(rows)
      assert row["status"] == status
      assert Scenarios.valid?(scope, [row], 1)
      refute Scenarios.valid?(scope, [row], 0)
      if status in ~w(fail excluded unverified), do: assert(problem.message =~ @extra)
    end
  end

  test "a saved pass retains every extra test and its distinct ExUnit ID" do
    {scope, [row], []} =
      observe([event(@primary, "main"), event(@extra, "first"), event(@extra, "second")])

    metrics = %{"additional_tests" => 2}
    assert Scenarios.valid?(scope, [row], 0, metrics)
    [first, second] = row["additional"]

    for damaged <- [
          [first],
          [first, first],
          [first, Map.put(second, "test_id", "main")],
          [first, Map.delete(second, "test_id")],
          [first, Map.put(second, "case_id", "other")]
        ] do
      refute Scenarios.valid?(scope, [Map.put(row, "additional", damaged)], 0, metrics)
    end
  end

  test "a skipped extra test cannot hide a failed assertion" do
    failure = Map.put(event(@extra, "last", "fail"), "failure", "assertion")
    {_, [row], [_]} = observe([event(@primary, "main"), event(@extra, "first", "skip"), failure])
    assert row["status"] == "fail"
    assert Behavior.decisive_test(row)["test_id"] == "last"
  end

  test "one primary may still bind to several obligations" do
    File.write!(
      "test/plumbline/behavior/other.feature",
      File.read!("test/plumbline/behavior/signal.feature")
      |> String.replace("signals.I1", "other.I1")
    )

    scope = Obligations.resolve([])
    main = Map.put(event(@primary, "shared"), "obligation", ["signals.I1", "other.I1"])
    rows = Scenarios.rows(scope, Obligations.proofs(scope, [main]))
    assert [%{"test_id" => "shared"}, %{"test_id" => "shared"}] = rows
    assert Scenarios.valid?(scope, rows, 0, %{})
  end

  test "new proof files need a test tagged for an existing named case" do
    main = event(@primary, "main")
    extra = event(@extra, "extra")

    for rows <- [
          [],
          [%{extra | "scenario" => "unknown"}],
          [Map.delete(extra, "scenario")],
          [%{extra | "obligation" => "other"}],
          [%{extra | "obligation" => ["signals.I1", "other"]}]
        ] do
      {_, _, issues} = observe([main | rows])
      assert issues != []
    end
  end
end
