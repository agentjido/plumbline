defmodule Plumbline.FeatureTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Plumbline.Behavior
  alias Plumbline.Behavior.{Feature, Scenarios}
  alias Plumbline.Contract.Execution
  alias Plumbline.Contract.Observation
  alias Plumbline.Evidence
  alias Plumbline.EvidenceHelper
  alias Plumbline.Lock
  alias Plumbline.Mutation.Subject
  alias Plumbline.Plan
  alias Plumbline.Plugins.{Obligations, Practice, TestEvidence}
  alias Plumbline.Report
  alias Plumbline.Tune
  alias Plumbline.Tune.Project

  @moduletag :tmp_dir
  @feature "test/plumbline/behavior/accounts/subscription.feature"
  @proof "test/plumbline/behavior/accounts_test.exs"
  @manifest "test/plumbline/standard.exs"
  @fixture File.read!(Path.expand("../fixtures/bdd/subscription.feature", __DIR__))
  @ids ~w(accept-incoming-signals complete-existing-work prevent-new-claims)
  @native """
  [%Plumbline.Standard.Requirement{
    id: "billing.I2", boundary: "Billing.count/1", must: "Count each signal once."
  }]
  """

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.mkdir_p!(Path.dirname(@feature))
    File.write!(@feature, @fixture)
    :ok
  end

  test "a feature activates behavior checks on its own and retains the complete scenario" do
    File.write!(".plumbline.exs", "[obligations: false]")
    assert Behavior.active?()
    assert {[%{id: "BR-001", boundary: @feature} = requirement], [], []} = Behavior.load()
    assert requirement.must =~ "expired subscription"
    assert Enum.sort(Map.keys(requirement.cases)) == @ids

    assert requirement.cases["prevent-new-claims"] == """
           Scenario: Prevent new claims
           Given the subscription has expired
           And a signal is available
           When an agent requests a claim
           Then the service rejects the request
           And the signal stays available\
           """

    plan = Plan.current()
    assert {:obligations, source, spec} = List.keyfind(plan, :obligations, 0)
    assert source =~ ".feature"
    assert spec.result_file
    standard = Project.for_project(plan)
    assert Obligations.proof_ids(standard.obligations) == Enum.map(@ids, &("BR-001/" <> &1))

    assert %{status: :fail, proofs: 0, scenarios: rows} =
             Practice.run(:obligations, [], fn _, _, _ -> flunk("unexpected suite") end)

    for row <- rows, do: assert(row["status"] == "missing")
  end

  test "a test binds to the stable pair of IDs across edits and different execution orders" do
    File.touch!(@proof)
    original = Practice.run(:obligations, [], command(events()))
    assert %{status: :pass, proofs: 3, tests: 3, obligations: 1} = original
    assert Enum.map(original.scenarios, & &1["scenario"]) == @ids

    for row <- original.scenarios do
      assert row["status"] == "pass"
      assert row["file"] == @proof
    end

    changed =
      @fixture
      |> String.replace("Accept incoming signals", "Store signals")
      |> String.replace("And the signal", "But the signal")
      |> String.replace("\n", "\r\n")

    File.write!(@feature, "# A comment\n" <> changed)
    rows = Enum.reverse(events())

    assert %{status: :pass, scenarios: [first | _]} =
             Practice.run(:obligations, [], command(rows))

    assert first["expected"] =~ "Store signals"
    assert first["id"] == "BR-001/accept-incoming-signals"
  end

  test "an incomplete ExUnit run leaves every declared scenario unverified" do
    File.touch!(@proof)
    broken = fn _, _, _ -> {"incomplete output", 1} end
    assert %{status: :fail, proofs: 0, scenarios: rows} = Practice.run(:obligations, [], broken)
    assert Enum.map(rows, & &1["scenario"]) == @ids
    for row <- rows, do: assert(row["status"] == "unverified")
  end

  test "a missing, repeated, skipped, failed or unrelated proof cannot pass" do
    File.touch!(@proof)
    [first | rest] = events()

    for {rows, status} <- [
          {rest, "missing"},
          {[%{first | scenario: "other"} | rest], "missing"},
          {[%{first | id: "another"} | events()], "duplicate"},
          {[%{first | status: "skip"} | rest], "skip"},
          {[%{first | status: "excluded"} | rest], "excluded"},
          {[Map.merge(first, %{status: "fail", failure: "assertion"}) | rest], "fail"},
          {[Map.merge(first, %{status: "fail", failure: "exception"}) | rest], "unverified"}
        ] do
      assert %{status: :fail, scenarios: [gap | _], findings: findings} =
               Practice.run(:obligations, [], command(rows))

      assert gap["status"] == status
      assert gap["id"] == "BR-001/accept-incoming-signals"

      if status == "fail" do
        assert "BR-001/accept-incoming-signals (assertion) at #{@proof}:12" in findings
      end
    end
  end

  test "reject incomplete or unsupported syntax with a file and line, without running text" do
    for invalid <- [
          "",
          "@obligation:BR-001\nFeature: Expiry",
          String.replace(@fixture, "@obligation:", "@invalid:"),
          String.replace(@fixture, "BR-001", "x/y"),
          String.replace(
            @fixture,
            "@scenario:prevent-new-claims",
            "@scenario:accept-incoming-signals"
          ),
          String.replace(@fixture, "Scenario:", "Scenario Outline:"),
          String.replace(@fixture, "Given", "When"),
          String.replace(@fixture, "When", "Given"),
          String.replace(@fixture, "Then", "And"),
          @fixture <> "Examples:\n|a|\n",
          @fixture <> "File.touch!(\"unsafe\")"
        ] do
      File.write!(@feature, invalid)
      assert {[], [], [diagnostic]} = Behavior.load()
      assert diagnostic =~ ~r/subscription\.feature:\d+ /
      assert Practice.run(:obligations, []).status == :fail
    end

    refute File.exists?("unsafe")
    assert {:error, _} = Feature.read("absent.feature")
    File.write!(@feature, <<255>>)
    assert {:error, _} = Feature.read(@feature)
  end

  test "merge native and Covenant obligations without allowing ID collisions" do
    File.write!(@manifest, @native)
    File.mkdir_p!("test/contracts")
    page = "test/contracts/retention.obligations.md"

    File.write!(
      page,
      "---\nmodules:\n  - Retention\n---\n### keep.I3\n- **must:** Retain data.\n"
    )

    scope = Obligations.resolve([])
    assert scope.issues == []
    assert Obligations.ids(scope) == ["BR-001", "billing.I2", "keep.I3"]

    assert [%{path: @feature, modules: []}, %{path: @manifest}, %{path: ^page}] =
             Obligations.entries(scope)

    File.write!(@manifest, String.replace(@native, "billing.I2", "BR-001"))
    assert {[], [], ["duplicate obligation BR-001"]} = Behavior.load()
    File.write!(@manifest, @native)
    File.write!(page, String.replace(File.read!(page), "keep.I3", "BR-001"))
    assert "duplicate obligation BR-001" in Obligations.resolve([]).issues
    File.write!("test/plumbline/behavior/second.feature", @fixture)
    assert {[_], [], ["duplicate obligation BR-001"]} = Behavior.load()
  end

  test "climb names the missing scenario before optional quality work and never writes a lock" do
    File.touch!(".formatter.exs")
    plan = Plan.current()
    {:obligations, _, spec} = List.keyfind(plan, :obligations, 0)
    {key, :required} = spec.result_file
    old = System.get_env(key)
    System.put_env(key, Path.expand("result.json"))
    on_exit(fn -> if old, do: System.put_env(key, old), else: System.delete_env(key) end)

    output =
      capture_io(fn ->
        assert_raise Mix.Error, fn -> Practice.execute(:obligations, [], false) end
      end)

    assert output =~ "BR-001 · 0/3 scenarios passed · An expired subscription"

    execution = %Execution{exit_code: 1, result_file: File.read!("result.json")}
    assert {:ok, obs} = Practice.decode(spec, execution)
    assert {:error, _} = Practice.decode(spec, %{execution | result_file: "invalid"})

    rows = EvidenceHelper.results(plan, ["obligations", "credo"], 95.0)
    actual = Observation.result("obligations", 1, obs)
    Evidence.save(Evidence.fingerprint(plan), [actual | Enum.reject(rows, &(&1.id == actual.id))])
    assert Plumbline.Runner.report().next =~ "BR-001/accept-incoming-signals"

    assert Plumbline.Report.preview(Plumbline.Runner.report(), 1) =~
             "Add a passing ExUnit test for BR-001/accept-incoming-signals"

    assert %{
             total: 4,
             repairs: [first],
             features: [%{source: :declaration, protection: :unprotected}]
           } =
             Report.climb(Plumbline.Runner.report(), 1)

    assert first.action == :add_proof
    assert first.scenario["id"] == "BR-001/accept-incoming-signals"
    assert first.message == Plumbline.Runner.report().next

    assert {:error, _} = Plumbline.Lock.propose(Plumbline.Runner.report(), true)
    refute File.exists?("test/plumbline/standard.lock")
  end

  test "a feature-only contract protects the specification, fixtures and bound tests" do
    File.touch!(@proof)
    File.mkdir_p!("test/plumbline/fixtures")
    File.write!("test/plumbline/fixtures/user.json", "{}")
    File.touch!(".formatter.exs")
    assert %{count: 3, digest: digest} = Behavior.contracts(nil)
    plan = Plan.current()
    rows = EvidenceHelper.results(plan, [], 97.0)
    Evidence.save(Evidence.fingerprint(plan), rows)
    assert Plumbline.Runner.report().state == :unmeasured
    result = Practice.run(:obligations, [], command(events()))
    actual = Observation.result("obligations", 0, %Observation{cases: result.scenarios})
    Evidence.save(Evidence.fingerprint(plan), [actual | Enum.reject(rows, &(&1.id == actual.id))])
    assert Plumbline.Runner.report().observations["obligations"].cases == result.scenarios
    assert {:ok, lock} = Plumbline.Lock.propose(Plumbline.Runner.report(), :build)
    assert lock =~ "behavior #{digest}"
    assert lock =~ "obligation BR-001"
    File.write!("test/plumbline/standard.lock", lock)
    original = Tune.run(only: "obligations")
    File.write!("base.json", JSON.encode!(original))
    File.write!(@feature, String.replace(@fixture, "rejects", "allows"))
    assert %{state: :stale, failures: ["behavior.lock"]} = Plumbline.Runner.report()
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "request maintainer review"

    assert %{repairs: [%{action: :review_contract}], scenarios: %{}} =
             Report.climb(Plumbline.Runner.report(), 5)

    [result] = Tune.run(only: "obligations", against: "base.json")["objectives"]
    assert "specification" in result["incomparable"]
    File.rm!(@feature)
    assert "behavior.lock" in Plumbline.Runner.report().failures
  end

  test "mutation selection uses the requirement ID and an explicit module" do
    File.touch!(@proof)
    scope = Obligations.resolve([])
    proofs = TestEvidence.measure(:obligation_tests, scope, command(events()))
    assert_raise Mix.Error, ~r/Specify --module/, fn -> Subject.select!(scope, proofs, [], []) end
    assert [request] = Subject.select!(scope, proofs, ["BR-001"], module: "Subscription")
    assert request["component"] == "BR-001"
    assert request["reviews"] == "test/plumbline/BR-001.survivors.json"
    assert map_size(request["tests"]) == 3
  end

  @cover "test/contracts/features/billing.feature"
  @example """
  @covers:billing.I2
  Feature: Count a signal once
    @scenario:retry
    Scenario: Ignore duplicate signals
    Given one signal
    When delivery repeats
    Then the count stays at one
  """

  defp existing do
    File.rm!(@feature)
    File.mkdir_p!(Path.dirname(@cover))

    File.write!(
      @manifest,
      String.replace(@native, "once.\"", ~s|once.", cases: %{"retry" => "One"}|)
    )

    File.touch!(@proof)
  end

  test "a feature can document locked cases without replacing their boundary or approval" do
    existing()
    before = Behavior.contracts(nil)
    original = Lock.policy(Plan.current(), :build)
    File.write!(@cover, @example)
    plan = Plan.current()

    assert {:obligations, "test/contracts/features/**/*.feature", _} =
             List.keyfind(plan, :obligations, 0)

    policy = Lock.policy(plan, :build)
    assert Lock.changes(%{policy: original}, policy) == []
    assert policy["contract " <> @cover]
    assert Behavior.contracts(nil) == before
    scope = Obligations.resolve([])
    assert [%{path: @manifest, modules: ["Billing"]}] = Obligations.entries(scope)
    proof = %{hd(events()) | obligation: "billing.I2", scenario: "retry"}
    assert %{scenarios: [row], status: :pass} = Practice.run(:obligations, [], command([proof]))
    assert row["feature_file"] == @cover
    assert row["steps"] =~ "Then the count stays at one"
    assert row["boundary"] == "Billing.count/1"
    assert row["expected"] == "One"
    assert Scenarios.valid?(scope, [row], 0)
    assert %{passed: 1} = Scenarios.run(scope, [feature: "billing"], command([proof]))
    baseline = Tune.run(only: "obligations")
    File.write!("baseline.json", JSON.encode!(baseline))
    File.write!(@cover, String.replace(@example, "one signal", "one delivery"))
    assert [objective] = Tune.run(only: "obligations", against: "baseline.json")["objectives"]
    assert "specification" in objective["incomparable"]

    assert ["Changed contract " <> @cover] =
             Lock.changes(%{policy: policy}, Lock.policy(Plan.current(), :build))

    File.rm!(@cover)
    assert ["Missing contract " <> @cover] = Lock.changes(%{policy: policy}, original)
  end

  test "reject stale, incomplete, extra, duplicate and malformed references" do
    existing()

    for {source, diagnostic} <- [
          {String.replace(@example, "billing.I2", "unknown"), "needs named cases"},
          {String.replace(@example, "retry", "other"), "exactly these cases"},
          {@example <> "@scenario:extra\nScenario: More\nGiven A\nWhen B\nThen C",
           "exactly these cases"},
          {@fixture, "Expected @covers:ID"}
        ] do
      File.write!(@cover, source)
      assert {[_], [_], [issue]} = Behavior.load()
      assert issue =~ diagnostic
      assert_raise Mix.Error, fn -> Scenarios.run(Obligations.resolve([]), []) end
    end

    File.write!(@cover, @example)
    File.write!("test/contracts/features/other.feature", @example)
    assert [message] = Obligations.resolve([]).issues
    assert message =~ "duplicates @covers:billing.I2"
    File.rm!(@manifest)
    File.rm!(@proof)
    assert Behavior.active?()
    assert List.keyfind(Plan.current(), :obligations, 0)
  end

  test "agent instructions also work for a named standard without a duplicate feature" do
    existing()
    File.rm!(@proof)
    assert %{repairs: [task]} = preview_missing()
    assert task.action == :add_proof
    assert task.scenario["id"] == "billing.I2/retry"
    assert task.scenario["expected"] == "One"
    refute Map.has_key?(task.scenario, "steps")
  end

  test "a cover preserves the original expectation and has independent protection" do
    existing()
    File.rm!(@proof)
    File.write!(@cover, @example)
    assert %{repairs: [task], features: [cover], specification: digest} = preview_missing()
    assert %{source: :covers, file: @cover, protection: :unprotected} = cover
    assert task.scenario["expected"] == "One"
    assert task.scenario["steps"] =~ "Then the count stays at one"
    policy = Lock.policy(Plan.current(), :build)
    report = Plumbline.Runner.report()

    assert %{features: [%{protection: :protected}]} =
             Report.climb(%{report | lock: %{policy: policy, through: :build, floor: nil}}, 1)

    File.write!(@cover, String.replace(@example, "stays at one", "is two"))
    assert %{specification: changed} = preview_missing()
    refute changed == digest

    File.write!(@cover, String.replace(@example, "retry", "missing"))

    assert %{specification: nil, repairs: [%{action: :review_contract, message: issue}]} =
             preview_missing()

    assert issue =~ "exactly these cases"
  end

  defp preview_missing do
    plan = Plan.current()
    {:obligations, _, spec} = List.keyfind(plan, :obligations, 0)
    {key, :required} = spec.result_file
    old = System.get_env(key)
    System.put_env(key, Path.expand("missing.json"))
    on_exit(fn -> if old, do: System.put_env(key, old), else: System.delete_env(key) end)

    capture_io(fn ->
      assert_raise Mix.Error, fn -> Practice.execute(:obligations, [], false) end
    end)

    assert {:ok, obs} =
             Practice.decode(spec, %Execution{
               exit_code: 1,
               result_file: File.read!("missing.json")
             })

    results = EvidenceHelper.results(plan, [], 95.0)
    row = Observation.result("obligations", 1, obs)
    Evidence.save(Evidence.fingerprint(plan), [row | Enum.reject(results, &(&1.id == row.id))])
    Report.climb(Plumbline.Runner.report(), 1)
  end

  test "selectors require unique matches and never invoke an unrelated suite" do
    alias Mix.Tasks.Plumbline.Behavior, as: Task
    assert capture_io(fn -> Task.run(["--help"]) end) =~ "--scenario"
    assert_raise Mix.Error, ~r/Usage/, fn -> Task.run(["--invalid"]) end

    assert_raise Mix.Error, ~r/each selector once/, fn ->
      Task.run(~w(--scenario a --scenario b))
    end

    assert_raise Mix.Error, ~r/No matching/, fn -> Task.run(~w(--feature absent)) end

    assert capture_io(fn ->
             assert_raise Mix.Error, ~r/Behavior failed/, fn ->
               Task.run(~w(--scenario prevent-new-claims))
             end
           end) =~ "Then the service rejects"

    File.write!(
      "test/plumbline/behavior/subscription.feature",
      String.replace(@fixture, "BR-001", "BR-002")
    )

    scope = Obligations.resolve([])

    for opts <- [[feature: "subscription"], [scenario: "prevent-new-claims"]] do
      assert_raise Mix.Error, ~r/Ambiguous/, fn -> Scenarios.run(scope, opts) end
    end

    assert %{scenarios: [row]} = Scenarios.run(scope, scenario: "BR-001/prevent-new-claims")
    assert row["status"] == "missing"
    assert %{scenarios: all} = Scenarios.run(scope, [])
    assert length(all) == 6
  end

  test "invalid records, duplicate IDs and missing rows cannot certify success" do
    File.touch!(@proof)
    scope = Obligations.resolve([])
    assert %{scenarios: rows} = Scenarios.run(scope, [], command(events()))
    [first | tail] = rows
    assert Scenarios.valid?(scope, rows, 0)

    for invalid <- [
          nil,
          [nil],
          tail,
          [first | rows],
          [%{first | "line" => nil} | tail],
          [%{first | "file" => "test/unrelated_test.exs"} | tail],
          [%{first | "status" => "skip"} | tail],
          [%{first | "id" => "forged"} | tail]
        ] do
      refute Scenarios.valid?(scope, invalid, 0)
    end

    assert %{status: :fail, scenarios: failed, findings: ["Incomplete ExUnit stream"]} =
             Scenarios.run(scope, [], fn _, _, _ -> {"", 1} end)

    assert Scenarios.valid?(scope, failed, 1)
    refute Scenarios.valid?(scope, failed, 0)
    assert ["Scenarios  0/3 passed" | _] = Report.scenarios(%{cases: failed})

    assert %{status: :fail, scenarios: [gap | _] = cases} =
             Scenarios.run(
               scope,
               [],
               command([%{hd(events()) | status: "excluded"} | tl(events())])
             )

    assert Scenarios.valid?(scope, cases, 1)
    assert List.last(Report.scenarios(%{cases: cases})) =~ "#{gap["id"]} at #{@proof}:12"
  end

  test "the command can list existing native scenarios without a feature or a saved report" do
    existing()
    File.rm!(@proof)

    output =
      capture_io(fn ->
        assert_raise Mix.Error, fn ->
          Mix.Tasks.Plumbline.Behavior.run(~w(--agent --scenario retry))
        end
      end)

    assert %{"scenarios" => [%{"id" => "billing.I2/retry", "status" => "missing"}]} =
             JSON.decode!(output)
  end

  defp events do
    for id <- @ids,
        do: %{
          id: "test " <> id,
          name: id,
          file: @proof,
          line: 12,
          obligation: "BR-001",
          scenario: id,
          status: "pass"
        }
  end

  defp command(rows) do
    fn "mix", ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All", @proof], _ ->
      events = Enum.map_join(rows, "", &("PLUMBLINE_TEST " <> JSON.encode!(&1) <> "\n"))
      {events <> "PLUMBLINE_SUITE #{length(rows)}\n", 0}
    end
  end
end
