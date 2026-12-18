defmodule Plumbline.BoundaryDeclarationsTest do
  use ExUnit.Case

  alias Plumbline.Behavior
  alias Plumbline.Plugins.Obligations
  alias Plumbline.Standard.{Exclusion, Requirement}

  @moduletag :tmp_dir
  @manifest "test/plumbline/standard.exs"
  @proof "test/plumbline/behavior/lock_test.exs"
  @cover "test/contracts/features/lock.feature"
  @reason "Only a maintainer can approve the lock."
  @negative %Requirement{
    id: "lock.I1",
    boundary: "Example.assess/0",
    must_not: "write the lock",
    reason: @reason,
    cases: %{"assessment" => "Zero write attempts."}
  }
  @positive %Requirement{id: "legacy id", boundary: "Example.read/0", must: "Read the lock."}
  @exclusion %Exclusion{
    id: "product.E1",
    capability: "Publish packages",
    reason: "CI owns releases."
  }
  @feature """
  @covers:lock.I1
  Feature: Protect the lock
    @scenario:assessment
    Scenario: Read the standard
      Given an approved lock
      When I assess the package
      Then no process attempts to write the lock
  """

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.mkdir_p!(Path.dirname(@proof))
    File.mkdir_p!(Path.dirname(@cover))
    :ok
  end

  defp resolve(entries) do
    File.write!(@manifest, inspect(entries, limit: :infinity))
    Obligations.resolve([])
  end

  defp event(status) do
    %{
      "file" => @proof,
      "line" => 3,
      "id" => "ExampleTest.test assess",
      "name" => "test assess",
      "obligation" => "lock.I1",
      "scenario" => "assessment",
      "status" => status
    }
  end

  test "preserve the positive rule format and existing ID grammar" do
    rule = %{@positive | reason: @reason, cases: %{"old name" => "Read the approved lock."}}
    assert %{issues: []} = resolve([@positive])
    assert {[@positive], [], []} = Behavior.load()
    assert Requirement.statement(@positive) == @positive.must
    assert %{issues: [], requirements: [^rule]} = resolve([rule])
    assert {[^rule], [], [], %{}, %{}} = Behavior.resolve()
  end

  test "negative rules keep their reason, expected result and named proof ID" do
    File.touch!(@proof)
    File.write!(@cover, @feature)
    scope = resolve([@negative, @exclusion])
    assert scope.issues == []
    assert {[@negative], [@proof], []} = Behavior.load()
    assert scope.covers["lock.I1"].boundary == @cover
    assert Obligations.ids(scope) == ["lock.I1"]
    assert Obligations.proof_ids(scope) == ["lock.I1/assessment"]
    assert [%{must: "Must not write the lock", modules: ["Example"]}] = Obligations.entries(scope)
    assert [rule] = Obligations.declarations(scope).cases
    assert %{"must_not" => "write the lock", "reason" => @reason} = rule
    refute Map.has_key?(rule, "must")

    assert %{status: :complete, cases: [proof], findings: []} =
             Obligations.proofs(scope, [event("pass")])

    assert %{
             "id" => "lock.I1/assessment",
             "status" => "pass",
             "must_not" => "write the lock",
             "reason" => @reason,
             "expected" => "Zero write attempts."
           } = proof

    File.write!(@cover, String.replace(@feature, "assessment", "another"))
    assert [issue] = Obligations.resolve([]).issues
    assert issue =~ "must cover exactly these cases"
  end

  test "no proof, a duplicate, a skipped test or an exception leaves the rule unverified" do
    File.touch!(@proof)
    scope = resolve([@negative])

    for {rows, status} <- [
          {[], "missing"},
          {[event("pass"), event("pass")], "duplicate"},
          {[event("skip")], "skip"},
          {[event("excluded")], "excluded"},
          {[Map.put(event("fail"), "failure", "exception")], "unverified"}
        ] do
      assert %{status: :partial, findings: [_], cases: [%{"status" => ^status}]} =
               Obligations.proofs(scope, rows)
    end

    failed = Map.put(event("fail"), "failure", "assertion")

    assert %{status: :complete, findings: [_], cases: [%{"status" => "fail"}]} =
             Obligations.proofs(scope, [failed])
  end

  test "a rule needs one direction and a negative rule needs a reason and named results" do
    for invalid <- [
          %{@positive | must: nil},
          %{@positive | reason: ""},
          %{@negative | must: "Write the lock"},
          %{@negative | must_not: " "},
          %{@negative | reason: nil},
          %{@negative | reason: "  "},
          %{@negative | id: "bad id"},
          %{@negative | id: "bad/id"},
          %{@negative | cases: nil},
          %{@negative | cases: %{}},
          %{@negative | cases: %{"bad/id" => "No attempt."}},
          %{@negative | cases: %{"assessment" => " "}}
        ] do
      assert %{requirements: [], issues: [_]} = resolve([invalid])
    end
  end

  test "reject incomplete exclusions and unsupported checks" do
    for invalid <- [
          %{@exclusion | id: "bad id"},
          %{@exclusion | capability: ""},
          %{@exclusion | reason: "  "},
          %{@exclusion | check: {:dependency, :credo}},
          %{@exclusion | check: {:direct_dependency, "credo"}},
          %{@exclusion | check: {:direct_dependency, nil}},
          %{@exclusion | check: {:direct_dependency, true}},
          %{@exclusion | check: {:direct_dependency, :" "}}
        ] do
      assert %{exclusions: [], issues: [_]} = resolve([invalid])
    end
  end

  test "literal maps cannot bypass required fields or replace the first value of a key" do
    for source <- [
          "[%{__struct__: Plumbline.Standard.Exclusion, id: \"product.E1\"}]",
          "[%{__struct__: Plumbline.Standard.Requirement, must: nil}]",
          String.replace(inspect([@negative]), "must_not:", ~s|must_not: "another", must_not:|),
          String.replace(inspect([@exclusion]), "reason:", ~s|reason: "another", reason:|)
        ] do
      File.write!(@manifest, source)
      assert {[], [], [_]} = Behavior.load()
    end
  end

  test "reserve IDs across rules, exclusions, features and Covenant" do
    other = %{@exclusion | id: "lock.I1"}

    for entry <- [@negative, other] do
      assert %{issues: ["duplicate obligation lock.I1"], requirements: [], exclusions: []} =
               resolve([other, entry])
    end

    path = "test/plumbline/behavior/lock.feature"
    File.write!(path, String.replace(@feature, "@covers:", "@obligation:"))
    assert %{issues: ["duplicate obligation lock.I1"]} = resolve([other])
    File.rm!(path)

    File.write!("test/contracts/lock.obligations.md", """
    ---
    modules: [Example]
    ---
    ### lock.I1
    - **must:** Read a lock.
    """)

    assert %{issues: ["duplicate obligation lock.I1"], covenants: %{}} = resolve([other])
    assert %{missing: ["lock.I1"]} = Obligations.resolve(["lock.I1"])

    File.write!("test/contracts/lock.obligations.md", """
    ---
    modules: [Example]
    ---
    ### lock.I1/assessment
    - **must:** Read a lock.
    """)

    assert %{issues: ["duplicate obligation lock.I1/assessment"]} = resolve([@negative])
  end

  test "exclusions reserve names without supplying tests or fulfilling required obligations" do
    checked = %{@exclusion | id: "product.E2", check: {:direct_dependency, :credo}}
    scope = resolve([checked, @exclusion])
    assert scope.issues == []
    assert scope.exclusions == [@exclusion, checked]
    assert scope.conflicts == ["product.E2"]
    assert Obligations.ids(scope) == []
    assert Obligations.entries(scope) == []
    assert Obligations.proof_ids(scope) == []
    assert Obligations.declarations(scope).cases == []

    assert %{status: :complete, metrics: %{executed: 0, missing: 0}, cases: [], findings: []} =
             Obligations.proofs(scope, [])

    assert %{missing: ["product.E1"], issues: [_]} = Obligations.resolve(["product.E1"])
    File.write!(@cover, String.replace(@feature, "lock.I1", "product.E1"))
    assert [issue] = Obligations.resolve([]).issues
    assert issue =~ "needs named cases"
  end

  test "unexpected tests cannot turn an exclusion into a passing proof" do
    File.touch!(@proof)
    scope = resolve([@exclusion])
    row = Map.put(event("pass"), "obligation", @exclusion.id)

    for rows <- [[], [row], [event("pass")]] do
      assert %{status: :partial, findings: [_], cases: []} = Obligations.proofs(scope, rows)
    end
  end
end
