defmodule Plumbline.Mutation.TriageTest do
  use ExUnit.Case, async: true

  alias Plumbline.Mutation.Triage

  @test_id "OtherTest:test existing"
  @control_file "test/other_test.exs"
  @compare %{"controls" => [@control_file]}
  @miss %{"failed" => [], "inconclusive" => []}
  @hit %{@miss | "failed" => [@test_id]}
  @timeout %{@miss | "inconclusive" => [@test_id]}

  defp report do
    mutants =
      for {name, index} <- Enum.with_index(~w(other called unknown called called called), 1) do
        %{
          "id" => "m#{index}",
          "module" => "Band",
          "function" => name <> "/1",
          "verdict" => "survived"
        }
      end

    %{
      "tests" => %{"BandTest:test edge" => %{}},
      "mutants" => mutants,
      "problems" => List.duplicate("unresolved", 6),
      "survivors" => Enum.map(mutants, &Map.put(&1, "sort", nil)),
      "reach" => %{"Band.other/1" => "uncalled", "Band.called/1" => "called"},
      "controls" => %{
        "files" => [@control_file],
        "tests" => %{
          @test_id => %{
            "module" => "OtherTest",
            "name" => "test existing",
            "line" => 5,
            "file" => @control_file
          }
        },
        "results" => %{
          "m1" => @miss,
          "m2" => @hit,
          "m3" => @miss,
          "m4" => @timeout,
          "m5" => @miss,
          "m6" => @miss
        }
      }
    }
  end

  test "rank called functions and missing detections first, retaining every pending ID once" do
    report = report()
    assert Triage.valid?(report, @compare)

    assert {%{"id" => "m5", "function" => "Band.called/1", "control" => "missed"}, triage} =
             Triage.review(report)

    assert triage.coverage == %{"missed" => 4, "detected" => 1, "inconclusive" => 1}
    assert triage.reach == %{"called" => 4, "uncalled" => 1, "unknown" => 1}

    assert [
             %{by_function: %{"Band.called/1" => ~w(m5 m6)}},
             %{reach: "unknown"},
             %{control: "inconclusive"},
             %{control: "detected"},
             %{reach: "uncalled"}
           ] = triage.groups

    assert triage.stop_when =~ "supported input"
    assert triage.action == :inspect_challenge
  end

  test "unknown calls and absent comparisons give no detection credit" do
    report = Map.drop(report(), ~w(controls reach))
    assert Triage.valid?(report, %{})
    report = put_in(report, ["survivors", Access.at(0), "sort"], "unpromised")
    report = update_in(report, ["problems"], &tl/1)
    report = put_in(report, ["mutants", Access.at(1), "function"], nil)
    assert {%{"id" => "m2", "function" => "unknown"}, triage} = Triage.review(report)
    assert triage.reach == %{"unknown" => 5}
    assert triage.coverage == %{"unmeasured" => 5}
    assert triage.controls == []
    assert triage.action == :review
  end

  test "a stop retains unresolved survivors and cannot hide a timeout or stale review" do
    report = Map.put(report(), "problems", ["pending"])
    [outside, detected, _, inconclusive | _] = report["survivors"]

    for row <- [outside, detected] do
      scoped = Map.put(report, "survivors", [row])
      assert {row_with_evidence, %{action: :stop_for_review}} = Triage.review(scoped)
      assert row_with_evidence["id"] == row["id"]

      assert {_, %{action: :inspect_challenge}} =
               Triage.review(Map.put(scoped, "problems", ["pending", "stale"]))
    end

    assert {_, %{action: :inspect_challenge}} =
             Triage.review(Map.put(report, "survivors", [inconclusive]))
  end

  test "reject mismatched calls, control inventories and incomplete survivor results" do
    report = report()
    refute Triage.valid?(report, %{})

    for invalid <- [
          Map.delete(report, "controls"),
          put_in(report, ["reach"], %{"Unknown.f/1" => "called"}),
          put_in(report, ["reach", "Band.other/1"], "missed"),
          put_in(report, ["controls", "files"], ["test/wrong_test.exs"]),
          put_in(report, ["controls", "tests", @test_id], %{}),
          put_in(report, ["controls", "tests", @test_id, "file"], "test/wrong_test.exs"),
          put_in(report, ["tests", @test_id], %{}),
          update_in(report, ["controls", "results"], &Map.delete(&1, "m1")),
          put_in(report, ["controls", "results", "m1"], %{}),
          put_in(report, ["controls", "results", "m1"], %{@hit | "inconclusive" => [@test_id]}),
          put_in(report, ["controls", "results", "m1", "failed"], ["wrong"])
        ] do
      refute Triage.valid?(invalid, @compare)
    end
  end
end
