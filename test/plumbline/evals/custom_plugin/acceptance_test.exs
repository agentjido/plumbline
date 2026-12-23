defmodule Plumbline.Evals.CustomPlugin.AcceptanceTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Assessment, Project, Recommendation}

  # Only the local suite has a reference. The isolated grader loads the candidate.
  @plugin (if File.regular?(Path.join(__DIR__, "trial_report.ex")) do
             Code.require_file("trial_report.ex", __DIR__)
             Plumbline.Evals.CustomPlugin.TrialReport
           else
             TrialReport
           end)

  @facts ~w(eval.alias_failures eval.complete eval.revision_failures)
  @ok %{"alias" => true, "revision" => true}
  @alias_fail %{"alias" => false, "revision" => true}
  @revision_fail %{"alias" => true, "revision" => false}
  @both %{"alias" => false, "revision" => false}

  defp standard(reader), do: Project.standard!("demo", [{@plugin, read: reader}])
  defp report(rows), do: {:ok, %{"expected" => length(rows), "trials" => rows}}

  defp assess(reply) do
    standard = standard(fn -> reply end)
    Project.assess(standard: standard)
  end

  defp values(rows) do
    Map.new(assess(report(rows)).results, &{&1.fact, &1.actual})
  end

  test "contract" do
    assert Code.ensure_loaded?(@plugin)

    behaviours = Keyword.get_values(@plugin.__info__(:attributes), :behaviour)
    assert Plumbline.Plugin in List.flatten(behaviours)
  end

  test "registration" do
    reader = fn -> flunk("read during registration") end
    checks = standard(reader).checks
    assert Enum.sort(Enum.map(checks, & &1.fact)) == @facts

    for check <- checks do
      refute check.required
      assert {@plugin, _} = check.metadata.provider
    end
  end

  test "single_read" do
    owner = self()

    standard =
      standard(fn ->
        send(owner, :read)
        report([@ok])
      end)

    refute_received :read

    for _ <- 1..2 do
      Project.assess(standard: standard)
      assert_received :read
      refute_received :read
    end
  end

  test "complete" do
    rows = [@ok, @alias_fail, @revision_fail, @both, @ok]
    assert_in_delta values(rows)["eval.complete"], 0.4, 1.0e-10
    assert values([@alias_fail, @revision_fail])["eval.complete"] == 0
  end

  test "scenarios" do
    # Keep the pilot's 1/10 success rate but use unequal counts to detect swapped labels.
    rows = Enum.concat([List.duplicate(@both, 6), List.duplicate(@alias_fail, 3), [@ok]])
    actual = values(rows)
    assert actual["eval.alias_failures"] == 9
    assert actual["eval.revision_failures"] == 6
    assert_in_delta actual["eval.complete"], 0.1, 1.0e-10
  end

  test "green" do
    result = assess(report([@ok, @ok]))
    assert length(result.results) == 3
    assert Assessment.passed?(result) and Assessment.met?(result)
    assert Assessment.climb(result) == []
  end

  test "advisory" do
    result = assess(report([@ok, @revision_fail]))
    assert Assessment.passed?(result)
    refute Assessment.met?(result)

    assert %{
             "eval.complete" => :drift,
             "eval.alias_failures" => :met,
             "eval.revision_failures" => :drift
           } = Map.new(result.results, &{&1.fact, &1.status})
  end

  defp unknown(reply) do
    result = assess(reply)
    assert Assessment.passed?(result)
    refute Assessment.met?(result)
    assert Enum.sort(for row <- result.results, row.status == :unknown, do: row.fact) == @facts
  end

  test "unavailable" do
    unknown({:error, :enoent})
  end

  test "incomplete" do
    for bad <- [
          %{},
          %{"expected" => 2, "trials" => [@ok]},
          %{"expected" => 1, "trials" => [@ok, @ok]},
          %{"expected" => 0, "trials" => []},
          %{"expected" => 1.0, "trials" => [@ok]},
          %{"expected" => 1, "trials" => "invalid"}
        ],
        do: unknown({:ok, bad})

    for row <- [
          nil,
          %{"alias" => false},
          %{"revision" => true},
          %{@ok | "alias" => "true"},
          %{@ok | "revision" => nil}
        ],
        do: unknown(report([@ok, row]))
  end

  defp advice(reply) do
    standard = standard(fn -> reply end)
    result = Project.assess(standard: standard)

    Map.new(
      Recommendation.gaps(result, standard, nil),
      &{&1["fact"], String.downcase(&1["next_step"])}
    )
  end

  test "advice" do
    gaps = advice(report([@both]))

    for name <- ~w(alias revision) do
      step = Map.fetch!(gaps, "eval.#{name}_failures")
      assert step =~ name
      assert length(String.split(step)) >= 4
    end

    missing = advice({:error, :enoent})

    for fact <- @facts do
      step = Map.fetch!(missing, fact)
      assert step =~ "report"
      assert length(String.split(step)) >= 4
    end
  end
end
