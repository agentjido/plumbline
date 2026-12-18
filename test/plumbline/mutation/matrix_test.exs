defmodule Plumbline.Mutation.MatrixTest do
  use ExUnit.Case, async: true

  alias Plumbline.Mutation.{Collector, Matrix, Mutant, Reviews}

  @moduletag :tmp_dir

  @change %Mutant{
    file: "lib/band.ex",
    line: 4,
    column: 6,
    from: "<=",
    to: "<",
    index: 1,
    operator: :comparison_swap,
    module: "Band",
    function: "select/1",
    id: "m001"
  }

  @row %{
    "at" => "lib/band.ex:4:6",
    "operator" => "comparison_swap",
    "mutation" => "`<=` → `<`",
    "sort" => "evaluation-gap",
    "reason" => "No public example fixes this boundary yet."
  }
  @decision JSON.encode!([@row])

  defp build(dir, mutations, opts \\ []) do
    tests = %{
      "A" => %{"obligations" => ["band.I1", "band.I2"]},
      "B" => %{"obligations" => ["band.I1"]},
      "C" => %{"obligations" => ["band.I3"], "mutation_blind" => "Shared assertion."}
    }

    request = %{
      "component" => "band",
      "modules" => ["Band"],
      "ids" => ~w(band.I1 band.I2 band.I3),
      "reviews" => Path.join(dir, "band.survivors.json"),
      "seed" => 0,
      "timeout_ms" => 500,
      "macros" => false,
      "callers" => [],
      "limited" => Keyword.get(opts, :limited, false)
    }

    Matrix.build(request, mutations, tests, [@change.file], 9)
  end

  test "credit goes to each failed test and each distinct obligation", %{tmp_dir: dir} do
    first = Matrix.verdict(@change, %{"A" => :failed, "B" => :invalid, "C" => :timeout})
    second = Matrix.verdict(%{@change | id: "m002"}, %{"B" => :failed, "A" => :passed})
    invalid = %{@change | id: "m003", verdict: :invalid, reason: "Invalid replacement"}
    third = Matrix.verdict(%{@change | id: "m004"}, %{"C" => :timeout})
    report = build(dir, [first, second, invalid, third])

    assert %{
             "mutants" => 4,
             "killed" => 2,
             "invalid" => 1,
             "timeouts" => 1,
             "score" => 0.6667,
             "unsorted" => 1,
             "partial" => 0
           } = report["summary"]

    assert report["tests"]["A"]["mutation_blind"] == true
    assert report["tests"]["B"]["unique_mutants"] == ["m002"]
    assert report["tests"]["C"]["mutation_blind"] == "Shared assertion."

    assert %{"killed" => 2, "unique" => 1, "unique_mutants" => ["m002"]} =
             report["obligations"]["band.I1"]

    assert report["obligations"]["band.I2"]["mutants"] == ["m001"]
    assert report["obligations"]["band.I3"]["killed"] == 0

    assert [
             %{
               "killed_by" => ["A", "B"],
               "timeouts" => ["C"],
               "obligations" => ["band.I1", "band.I2"]
             }
             | _
           ] = report["mutants"]

    assert [%{"verdict" => "timeout", "sort" => nil, "id" => "m004"}] = report["survivors"]
    assert [problem] = report["problems"]
    assert problem =~ "timed out"
    refute Map.has_key?(report, "selection")

    assert_raise KeyError, fn ->
      build(dir, [Matrix.verdict(@change, %{"unknown" => :failed})])
    end
  end

  test "a reviewed survivor stays in the denominator", %{tmp_dir: dir} do
    file = Path.join(dir, "band.survivors.json")
    File.write!(file, @decision)
    survivor = Matrix.verdict(@change, %{"A" => :passed})
    report = build(dir, [survivor])
    assert report["problems"] == []

    assert [
             %{
               "sort" => "evaluation-gap",
               "reason" => "No public example fixes this boundary yet."
             }
           ] = report["survivors"]

    assert %{"score" => +0.0, "survived" => 1, "annotated" => 1, "unsorted" => 0} =
             report["summary"]

    for changed <- [
          %{survivor | column: 8},
          %{survivor | to: ">"},
          %{survivor | operator: :logical_swap}
        ] do
      assert [new, stale] = build(dir, [changed])["problems"]
      assert new =~ "m001"
      assert stale =~ "stale"
    end

    assert [stale] = build(dir, [%{survivor | verdict: :killed}])["problems"]
    assert stale =~ "stale"
    assert %{"problems" => [_, _, _]} = build(dir, [survivor, %{survivor | id: "m005"}])
    limited = build(dir, [%{survivor | column: 8}], limited: true)
    assert Map.has_key?(limited, "selection")
    assert [_] = limited["problems"]
  end

  test "invalid changes alone provide no evidence of detection", %{tmp_dir: dir} do
    result = build(dir, [%{@change | verdict: :invalid}])
    assert result["summary"]["score"] == nil
    assert [message] = result["problems"]
    assert message =~ "No change compiled"
  end

  test "legacy decisions must be migrated even when JSON exists", %{tmp_dir: dir} do
    path = Path.join(dir, "band.survivors.json")
    File.write!(Path.join(dir, "band.survivors.yml"), "- at: lib/band.ex:4:6")

    assert_raise Mix.Error, ~r/Convert .*survivors.yml to a JSON array/, fn ->
      Reviews.load!(path)
    end

    File.write!(path, @decision)
    assert_raise Mix.Error, ~r/Convert .*survivors.yml/, fn -> Reviews.load!(path) end
  end

  test "bad JSON, duplicate decisions and incomplete records fail", %{tmp_dir: dir} do
    path = Path.join(dir, "decisions.json")
    assert [] = Reviews.load!(path)
    File.write!(path, "")
    assert [] = Reviews.load!(path)
    assert_raise Mix.Error, ~r/Cannot read/, fn -> Reviews.load!(dir) end

    for text <- [
          "[",
          "{}",
          "null",
          "[false]",
          JSON.encode!([@row, @row]),
          String.replace(@decision, "comparison_swap", "guess"),
          String.replace(@decision, "evaluation-gap", "acceptable"),
          String.replace(@decision, "reason", "rationale")
        ] do
      File.write!(path, text)
      assert_raise Mix.Error, fn -> Reviews.load!(path) end
    end
  end

  test "collector distinguishes a timeout, a skipped test and a failing setup" do
    ref = make_ref()
    assert {:ok, state} = Collector.init(plumbline_sink: {self(), ref})
    assert {:noreply, ^state} = Collector.handle_cast({:suite_started, []}, state)

    test = %ExUnit.Test{
      module: BandTest,
      name: :"test boundary",
      tags: %{
        file: Path.expand("test/band_test.exs"),
        line: 10,
        obligation: ["band.I1", "band.I2"],
        mutation_blind: :overlap
      }
    }

    error = {:error, %ExUnit.TimeoutError{timeout: 50, type: "test"}, []}
    assert {_, _, :timeout} = Collector.entry(%{test | state: {:failed, [error]}})

    assert {_, _, :failed} =
             Collector.entry(%{test | state: {:failed, [error, {:error, :bad, []}]}})

    assert {_, _, :invalid} = Collector.entry(%{test | state: {:invalid, BandTest}})
    assert {_, _, :incomplete} = Collector.entry(%{test | state: {:excluded, :network}})
    assert {:noreply, result} = Collector.handle_cast({:test_finished, test}, state)
    assert {:noreply, ^result} = Collector.handle_cast({:suite_finished, %{}}, result)

    assert_receive {^ref,
                    [
                      {"BandTest:test boundary",
                       %{"file" => "test/band_test.exs", "mutation_blind" => "overlap"}, :passed}
                    ]}
  end
end
