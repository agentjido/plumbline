defmodule Plumbline.ProductBoundariesTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Plumbline.Behavior.{Boundaries, Scenarios}
  alias Plumbline.Contract.{Execution, Observation}
  alias Plumbline.{Evidence, EvidenceHelper, Lock, Plan, Report, Tune}
  alias Plumbline.Plugins.{Obligations, Practice}
  alias Plumbline.Standard.{Exclusion, Requirement}

  @moduletag :tmp_dir
  @manifest "test/plumbline/standard.exs"
  @proof "test/plumbline/behavior/read_test.exs"
  @standard "test/plumbline/standard.lock"
  @negative %Requirement{
    id: "store.N1",
    boundary: "Store.read/1",
    must_not: "insert missing rows",
    reason: "Only an explicit save creates a record.",
    cases: %{"missing" => "No row is inserted."}
  }
  @check %Exclusion{
    id: "store.X1",
    capability: "Send data to a billing service",
    reason: "The host owns billing.",
    check: {:direct_dependency, :remote_billing}
  }
  @prose %Exclusion{
    id: "store.X2",
    capability: "Compute tax",
    reason: "The host sets tax policy."
  }

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!(".formatter.exs")
    File.mkdir_p!(Path.dirname(@proof))
    :ok
  end

  test "a passing climb keeps all boundaries and reasons outside the repair limit" do
    declare([@negative, @check, @prose])
    File.touch!(@proof)
    assert [_, %{check: %{status: :unverified}}, _] = Boundaries.rows(Plumbline.Runner.report())
    assert %{ci: "pass", boundaries: [negative, technical, prose]} = measure(["pass"])
    assert %{kind: :must_not, status: :pass, cases: %{"store.N1/missing" => "pass"}} = negative
    assert %{status: :declared, check: %{status: :clear, app: :remote_billing}} = technical
    assert technical.check.limits =~ "transitive"
    assert %{kind: :exclusion, status: :declared, check: nil} = prose
    assert Report.agent(Plumbline.Runner.report()).boundaries == [negative, technical, prose]
    text = Plumbline.Report.preview(Plumbline.Runner.report(), 1)
    for rule <- [@negative, @check, @prose], do: assert(text =~ rule.reason)
    assert text =~ "No technical check"
    assert text =~ "direct dependency"
    assert text =~ "Scope changes require maintainer review"
    assert text =~ "must not insert missing rows"
    File.write!(@proof, "# different proof")

    assert [%{status: :unverified}, %{check: %{status: :unverified}}, _] =
             Boundaries.rows(Plumbline.Runner.report())
  end

  test "a declaration with no check is not proof and does not require a test" do
    declare([@prose])
    result = Practice.run(:obligations, [], fn _, _, _ -> flunk("unexpected tests") end)
    assert %{proofs: 0, tests: 0, obligations: 0, status: :pass} = result

    assert %{ci: "pass", boundaries: [%{status: :declared, check: nil}], repairs: []} =
             measure([])

    assert {:ok, proposal} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    assert proposal =~ "behavior "
    refute proposal =~ "obligation store.X2"
  end

  test "a forbidden direct dependency fails a check even with no named proofs" do
    declare([%{@check | check: {:direct_dependency, :credo}}, @prose])
    scope = Obligations.resolve([])
    assert scope.conflicts == [@check.id]
    assert %{status: :fail, proofs: 0} = Practice.run(:obligations, [])
    assert [%{"status" => "fail"}] = Tune.run(only: "obligation_tests")["objectives"]

    assert_raise Mix.Error, ~r/Fix the declarations and passing proofs/, fn ->
      Plumbline.Mutation.run([], [], fn _, _, _ -> flunk("unexpected mutation worker") end)
    end

    assert %{
             ci: "fail",
             failures: ["obligations"],
             boundaries: [technical, _],
             repairs: [%{action: :restore_boundary, id: "store.X1"}]
           } = measure([])

    assert technical.status == :declared
    assert technical.check.status == :violated
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Restore store.X1"
    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    refute Scenarios.valid?(scope, [], 0, %{"boundary_checks" => 1, "boundary_violations" => 1})
    refute Scenarios.valid?(scope, [], 1, %{})
    refute Scenarios.valid?(scope, [], 1, %{"boundary_checks" => 1, "boundary_violations" => 0})
  end

  test "the real independent step writes and decodes exact static evidence" do
    declare([%{@check | check: {:direct_dependency, :credo}}])
    {_, _, spec} = List.keyfind(Plan.current(), :obligations, 0)
    {key, :required} = spec.result_file
    System.put_env(key, "result.json")

    try do
      capture_io(fn ->
        assert_raise Mix.Error, ~r/obligations failed/, fn ->
          Practice.execute(:obligations, [], false)
        end
      end)

      data = File.read!("result.json")

      assert {:ok,
              %{
                metrics: %{"boundary_checks" => 1, "boundary_violations" => 1},
                findings: [%{id: "store.X1"}]
              }} =
               Practice.decode(spec, %Execution{exit_code: 1, result_file: data})

      assert {:error, _} = Practice.decode(spec, %Execution{exit_code: 0, result_file: data})
    after
      System.delete_env(key)
    end
  end

  test "a failed negative proof requires repair and absent or skipped proofs stay unverified" do
    declare([@negative])
    File.touch!(@proof)

    assert %{
             ci: "fail",
             boundaries: [%{status: :fail}],
             repairs: [%{action: :restore_boundary, scenario: scenario}]
           } = measure(["fail"])

    assert scenario["must_not"] == @negative.must_not
    assert scenario["reason"] == @negative.reason
    assert scenario["expected"] == @negative.cases["missing"]
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Restore the negative guarantee"
    scope = Obligations.resolve([])
    passed = Map.put(scenario, "status", "pass")
    assert Scenarios.valid?(scope, [passed], 0)
    refute Scenarios.valid?(scope, [passed], 0, %{"proofs" => 0, "tests" => 1})
    refute Scenarios.valid?(scope, [passed], 0, %{"proofs" => 1, "tests" => 0})

    for key <- ["test_id", "reason", "must_not"] do
      refute Scenarios.valid?(scope, [Map.delete(passed, key)], 0)
    end

    for statuses <- [[], ["excluded"], ["unverified"]] do
      assert %{ci: "fail", boundaries: [%{status: :unverified}], repairs: [repair]} =
               measure(statuses)

      assert repair.action in [:add_proof, :verify_evidence]
    end
  end

  test "one ExUnit event cannot supply two different negative scenario tags" do
    rule = %{@negative | cases: %{"absent" => "No insert.", "expired" => "No insert."}}
    declare([rule])
    File.touch!(@proof)
    scope = Obligations.resolve([])

    [first, second] =
      for row <- Scenarios.rows(scope, Obligations.proofs(scope, [])) do
        Map.merge(row, %{
          "file" => @proof,
          "line" => 2,
          "test_id" => "Store.test read",
          "status" => "pass"
        })
      end

    metrics = %{"proofs" => 2, "tests" => 2}
    refute Scenarios.valid?(scope, [first, second], 0, metrics)
    other = Map.put(second, "test_id", "Store.test expired")
    assert Scenarios.valid?(scope, [first, other], 0, metrics)
    refute Scenarios.valid?(scope, [first, other], 0, %{})
  end

  test "the independent base rejects a weakened standard even after local lock replacement" do
    declare([@negative, @check, @prose])
    File.write!(@proof, "# protected")
    %{specification: original} = measure(["pass"])
    assert {:ok, lock} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    File.write!(@standard, lock)
    File.write!("base.lock", lock)
    assert [%{protection: :protected} | _] = Boundaries.rows(Plumbline.Runner.report())
    File.write!(@proof, "# weakened")
    assert %{repairs: [%{action: :review_contract}]} = Report.climb(Plumbline.Runner.report(), 1)
    File.write!(@proof, "# protected")

    for change <- [
          [@negative, @prose],
          [@negative, %{@check | check: nil}, @prose],
          [@negative, @check, %{@prose | reason: "A new reason"}]
        ] do
      declare(change)

      assert %{ci: "fail", specification: different, repairs: [%{action: :review_contract}]} =
               Report.climb(Plumbline.Runner.report(), 1)

      refute original == different
    end

    measure(["pass"], ["format"])

    assert %{
             repairs: [
               %{action: :review_contract, message: review},
               %{action: :inspect, message: fix} | _
             ]
           } =
             Report.climb(Plumbline.Runner.report(), 5)

    assert fix =~ "mix format"
    assert Plumbline.Report.preview(Plumbline.Runner.report(), 2) =~ "  1. #{review}\n  2. #{fix}"

    File.rm!(@standard)
    measure(["pass"])
    assert {:ok, replacement} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    File.write!(@standard, replacement)
    System.put_env("PLUMBLINE_BASE_LOCK", "base.lock")

    try do
      assert_raise Mix.Error, ~r/Restore the approved/, &Lock.read/0
    after
      System.delete_env("PLUMBLINE_BASE_LOCK")
    end
  end

  defp declare(entries), do: File.write!(@manifest, inspect(entries, limit: :infinity))

  defp measure(statuses, failures \\ []) do
    plan = Plan.current()
    {_, _, spec} = List.keyfind(plan, :obligations, 0)
    scope = spec.settings.scope

    events =
      for status <- statuses do
        %{
          "file" => @proof,
          "line" => 2,
          "id" => "StoreTest.test absent",
          "name" => "test absent",
          "obligation" => @negative.id,
          "scenario" => "missing",
          "status" => status,
          "failure" => "assertion"
        }
      end

    proof = Obligations.proofs(scope, events) |> Boundaries.assess(scope)
    code = if proof.findings == [], do: 0, else: 1

    json =
      JSON.encode!(%{
        metrics:
          Map.merge(Boundaries.metrics(scope), %{
            tests: length(events),
            proofs: Enum.count(statuses, &(&1 == "pass"))
          }),
        cases: Scenarios.rows(scope, proof),
        findings: Enum.map(proof.findings, &Map.take(&1, [:message, :id]))
      })

    assert {:ok, obs} = Practice.decode(spec, %Execution{exit_code: code, result_file: json})
    row = Observation.result("obligations", code, obs)
    others = Enum.reject(EvidenceHelper.results(plan, failures, 100.0), &(&1.id == row.id))
    Evidence.save(Evidence.fingerprint(plan), [row | others])
    Report.climb(Plumbline.Runner.report(), 1)
  end
end
