defmodule Plumbline.Mutation.StrengthTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.{Challenge, Climb}
  alias Plumbline.Behavior.Scenarios
  alias Plumbline.Contract.Observation
  alias Plumbline.Evidence
  alias Plumbline.EvidenceHelper
  alias Plumbline.Mutation.{Matrix, Mutant, Reports, Strength, Subject}
  alias Plumbline.Plan
  alias Plumbline.Plugins.Obligations
  alias Plumbline.Report

  @moduletag :tmp_dir
  @proof "test/plumbline/behavior/band_test.exs"
  @id "band.I1"
  @extra %{
    "test_id" => "ExtraTest.test boundary",
    "file" => "test/contracts/strength/edge_test.exs",
    "line" => 9,
    "status" => "pass"
  }
  @change %Mutant{
    file: "lib/band.ex",
    module: "Band",
    function: "short?/1",
    line: 2,
    column: 24,
    operator: :integer_shift,
    index: 1,
    from: "10",
    to: "11"
  }

  setup %{tmp_dir: dir} do
    root = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(root) end)
    File.mkdir_p!(Path.dirname(@proof))
    File.mkdir_p!("lib")
    File.touch!(".formatter.exs")
    File.touch!(@proof)
    File.write!(@change.file, "defmodule Band do\n  def short?(n), do: n <= 10\nend\n")

    File.write!("test/plumbline/standard.exs", """
    [%Plumbline.Standard.Requirement{
      id: "band.I1", boundary: "Band.short?/1", must: "The short band ends at ten.",
      cases: %{"edge" => "Ten is short.", "over" => "Eleven is long."}
    }]
    """)

    measure()
    :ok
  end

  test "shared detections count once for the group and once for each passing case" do
    assert [%{status: :unmeasured}] = Strength.assess(Plumbline.Runner.report())
    save()
    report = Plumbline.Runner.report()

    assert [%{obligation: @id, status: :measured, scope: :complete} = strength] =
             Strength.assess(report)

    assert %{killed: 2, survived: 1, timeouts: 0, invalid: 0} = strength
    assert strength.challenge_set =~ ~r/^[A-F0-9]{64}$/

    assert [
             %{id: "band.I1/edge", killed: 2, unique: 1},
             %{id: "band.I1/over", killed: 1, unique: 0}
           ] = Enum.sort_by(strength.cases, & &1.id)

    assert %{ci: "pass", repairs: [repair]} = Report.climb(report, 1)
    assert %{action: :strengthen_proof, advisory: true, survivor: %{"id" => "m003"}} = repair
    assert Report.preview(report, 1) =~ "1. Advisory · #{repair.message}"
    refute Map.has_key?(repair, :scenario)

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "band.I1/over · 1 detected · 0 unique"
  end

  test "a standalone feature prompts the agent to choose a module before a challenge" do
    File.rm!("test/plumbline/standard.exs")

    File.write!("test/plumbline/behavior/band.feature", """
    @obligation:band.I1
    Feature: The short band ends at ten
      @scenario:edge
      Scenario: At the edge
        Given a band
        When the input is ten
        Then it is short
      @scenario:over
      Scenario: Above the edge
        Given a band
        When the input is eleven
        Then it is long
    """)

    measure()

    assert [%{action: :select_module, command_prefix: prefix}] =
             Strength.assess(Plumbline.Runner.report())

    assert prefix == ~w(mix plumbline.challenge band.I1 --module)
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "band.I1 --module MODULE"

    assert capture_io(fn -> Challenge.run(["--help"]) end) =~
             "--module"

    assert capture_io(fn -> Climb.run(["--help"]) end) =~
             "proof_strength"
  end

  test "the comparison key changes with source or challenge settings and preserves replay options" do
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "mix plumbline.challenge band.I1"

    save()
    assert [%{challenge_set: original}] = Strength.assess(Plumbline.Runner.report())
    save(seed: 42, timeout: 400, macros: true, caller: "lib/client.ex")
    assert [%{challenge_set: different, run: run}] = Strength.assess(Plumbline.Runner.report())
    refute different == original

    assert run ==
             ~w(mix plumbline.challenge band.I1 --macros --caller lib/client.ex --seed 42 --timeout 400)

    File.write!(@change.file, "# changed boundary\n", [:append])
    measure()
    save()
    assert [%{challenge_set: changed}] = Strength.assess(Plumbline.Runner.report())
    refute changed == original
  end

  test "timeouts and reviewed survivors have no detection credit" do
    save([], :timeout)

    assert %{
             proof_strength: [%{timeouts: 1, survived: 0, killed: 2}],
             repairs: [%{action: :inspect_challenge}]
           } =
             Report.climb(Plumbline.Runner.report(), 1)

    File.write!(
      "test/plumbline/band.I1.survivors.json",
      JSON.encode!([
        %{
          "at" => "lib/band.ex:2:24",
          "operator" => "integer_shift",
          "mutation" => "`10` → `11`",
          "reason" => "Requires further review",
          "sort" => "equivalent"
        }
      ])
    )

    measure()
    save()

    assert %{proof_strength: [%{killed: 2, survived: 1, problems: 0}], repairs: []} =
             Report.climb(Plumbline.Runner.report(), 1)
  end

  test "a protected passing proof needs maintainer review" do
    assert {:ok, lock} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    File.write!("test/plumbline/standard.lock", lock)
    save()
    assert %{ci: "pass", repairs: [repair]} = Report.climb(Plumbline.Runner.report(), 1)
    assert %{action: :review_proof, advisory: true} = repair
    assert repair.message =~ "test/contracts/strength/"
    assert File.read!("test/plumbline/standard.lock") == lock
  end

  test "only separate tests catch the survivor, leaving an open decision and no repair slot" do
    control = "test/existing_test.exs"
    File.write!(control, "# control")
    measure()
    path = save()
    report = Plumbline.Runner.report()
    [before] = Strength.assess(report)
    assert hd(Strength.repairs([before], %{})).message =~ "--control"

    matrix = path |> File.read!() |> JSON.decode!() |> Map.delete("digest")
    key = "ExistingTest:test check"
    test = %{"file" => control, "module" => "ExistingTest", "name" => "test check", "line" => 1}

    controls = %{
      "files" => [control],
      "tests" => %{key => test},
      "results" => %{"m003" => %{"failed" => [key], "inconclusive" => []}}
    }

    matrix =
      Map.merge(matrix, %{"controls" => controls, "reach" => %{"Band.short?/1" => "called"}})

    assert Reports.describe(matrix, path) =~ "1 to review"
    Reports.save!(matrix, Evidence.fingerprint(report.plan))

    assert [%{triage: %{action: :stop_for_review}, problems: 1, report: ^path} = paused] =
             Strength.assess(report)

    assert paused.run == ~w(mix plumbline.challenge band.I1 --control test/existing_test.exs)
    assert paused.killed == before.killed and paused.cases == before.cases
    refute paused.challenge_set == before.challenge_set
    assert Strength.preview([paused]) =~ "1 detected by other tests"
    assert Strength.preview([paused]) =~ "Stop for review"
    assert Strength.repairs([paused], %{}) == []

    assert [%{obligation: "other.I2"}] =
             Strength.repairs([paused, %{before | obligation: "other.I2"}], %{})

    File.write!(control, "# a different comparison")
    measure()
    assert [%{status: :unverified}] = Strength.assess(Plumbline.Runner.report())
    Reports.save!(matrix, Evidence.fingerprint(report.plan))
    [changed] = Strength.assess(Plumbline.Runner.report())
    refute changed.challenge_set == paused.challenge_set
  end

  test "primary and supplemental proofs share credit within one scenario" do
    report = with_extra(Plumbline.Runner.report(), @extra)
    save([], :passed, report)

    assert [%{killed: 3, survived: 0, cases: cases}] = Strength.assess(report)

    assert [
             %{id: "band.I1/edge", killed: 3, unique: 2},
             %{id: "band.I1/over", killed: 1, unique: 0}
           ] = Enum.sort_by(cases, & &1.id)

    for change <- [%{"test_id" => "Other.test boundary"}, %{"line" => 10}] do
      changed = with_extra(report, Map.merge(@extra, change))
      assert [%{status: :unverified}] = Strength.assess(changed)
    end
  end

  test "a passing primary cannot hide an excluded or unidentified supplemental test" do
    for test <- [Map.put(@extra, "status", "excluded"), Map.delete(@extra, "test_id")] do
      report = with_extra(Plumbline.Runner.report(), test)
      assert_raise Mix.Error, ~r/No clean test baseline/, fn -> save([], :passed, report) end
    end
  end

  test "a single selected change cannot establish strength or replace a complete run" do
    save(only: "m001")
    assert [%{status: status}] = Strength.assess(Plumbline.Runner.report())
    assert status in [:unmeasured, :unverified]
    save()

    assert [%{scope: :complete, killed: 2, survived: 1}] =
             Strength.assess(Plumbline.Runner.report())
  end

  test "edited reports and an old challenge after a fresh CI pass give no credit" do
    path = save()
    File.write!(path, String.replace(File.read!(path), "m003", "m999"))
    assert [%{status: :unverified}] = Strength.assess(Plumbline.Runner.report())
    save()
    File.write!(@proof, "# updated proof")
    measure()
    assert %{state: :measured, failures: []} = report = Plumbline.Runner.report()
    assert [%{status: :unverified}] = Strength.assess(report)
  end

  test "a report that names a different proof cannot give credit or break the human climb" do
    save()
    report = Plumbline.Runner.report()

    changed =
      put_in(
        report,
        [:observations, "obligations", :cases, Access.at(0), "test_id"],
        "Other.test edge"
      )

    assert %{proof_strength: [%{status: :unverified, action: :challenge}]} =
             Report.climb(changed, 1)

    assert Report.preview(changed) =~ "band.I1 · unverified · mix plumbline.challenge band.I1"
    refute Report.preview(changed) =~ "2 killed"
  end

  defp with_extra(report, extra) do
    put_in(report, [:observations, "obligations", :cases, Access.at(0), "additional"], [extra])
  end

  defp measure do
    plan = Plan.current()
    scope = Obligations.resolve([])

    events =
      for {name, line} <- [{"edge", 4}, {"over", 7}] do
        %{
          "id" => "BandTest.test " <> name,
          "file" => @proof,
          "line" => line,
          "status" => "pass",
          "obligation" => @id,
          "scenario" => name
        }
      end

    cases = Scenarios.rows(scope, Obligations.proofs(scope, events))
    row = Observation.result("obligations", 0, %Observation{cases: cases})
    others = Enum.reject(EvidenceHelper.results(plan, [], 97.0), &(&1.id == row.id))
    Evidence.save(Evidence.fingerprint(plan), [row | others])
  end

  defp save(opts \\ [], last \\ :passed, report \\ Plumbline.Runner.report()) do
    proofs = %Observation{cases: report.observations["obligations"].cases}
    [group] = Subject.select!(Obligations.resolve([]), proofs, [@id], opts)

    tests =
      for {id, data} <- group["tests"], into: %{} do
        [mod, name] = String.split(id, ".", parts: 2)
        {mod <> ":" <> name, Map.merge(data, %{"module" => mod, "name" => name})}
      end

    shared = %{@change | id: "m001", operator: :return_nil, from: "n <= 10", to: "nil"}

    changes =
      for {mutant, edge, over} <- [
            {shared, :failed, :failed},
            {%{@change | id: "m002", to: "9"}, :failed, :passed},
            {%{@change | id: "m003"}, last, :passed}
          ],
          opts[:only] in [nil, mutant.id] do
        outcomes = %{
          "BandTest:test edge" => edge,
          "BandTest:test over" => over,
          "ExtraTest:test boundary" => :failed
        }

        Matrix.verdict(mutant, Map.take(outcomes, Map.keys(tests)))
      end

    matrix = Matrix.build(group, changes, tests, [@change.file], 1)
    Reports.save!(matrix, Evidence.fingerprint(report.plan))
  end
end
