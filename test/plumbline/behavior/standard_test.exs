defmodule Plumbline.Behavior.StandardTest do
  use ExUnit.Case

  alias Plumbline.Behavior
  alias Plumbline.Contract.Observation
  alias Plumbline.Plan
  alias Plumbline.Plugins.Practice
  alias Plumbline.Tune
  alias Plumbline.Tune.Project

  @moduletag :tmp_dir
  @manifest "test/plumbline/standard.exs"
  @file_name "test/plumbline/behavior/lookup_test.exs"
  @requirement """
  %Plumbline.Standard.Requirement{
    id: "lookup.I1",
    boundary: "Catalog.lookup/1",
    must: "Keep the input type",
    cases: %{"map" => "Returns a map", "struct" => "Returns a struct"}
  }
  """

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.mkdir_p!(Path.dirname(@file_name))
    File.write!(@manifest, "[#{@requirement}]")
    File.touch!(@file_name)
  end

  @tag obligation: "plumbline.standard.I1", scenario: "disabled"
  test "the standard owns the required IDs even when a package disables the check" do
    File.write!(".plumbline.exs", "[obligations: false]")
    plan = Plan.current()

    assert {:obligations, _, %{args: ["plumbline.step", "obligations", "[]"]}} =
             List.keyfind(plan, :obligations, 0)

    %{steps: steps} = Project.for_project(plan)
    declarations = Enum.find(steps, &(&1.id == :obligations))
    proofs = Enum.find(steps, &(&1.id == :obligation_tests))
    assert declarations.required_cases == ["lookup.I1"]
    assert proofs.required_cases == ~w(lookup.I1/map lookup.I1/struct)

    wrong = %Observation{
      metrics: %{missing: 0},
      cases: [%{"id" => "other", "status" => "pass"}]
    }

    assert Project.assess(proofs, wrong)["status"] == "unverified"
    assert [row] = Tune.run(only: "obligations")["objectives"]
    assert row["status"] == "pass"

    assert [
             %{
               "boundary" => "Catalog.lookup/1",
               "must" => "Keep the input type",
               "cases" => %{"struct" => "Returns a struct"}
             }
           ] = row["evidence"]["cases"]
  end

  @tag obligation: "plumbline.standard.I1", scenario: "invalid"
  test "invalid, duplicate and missing declarations are specification gaps" do
    for source <- [
          "[]",
          "nil",
          "[%{}]",
          "[",
          "[#{String.trim(@requirement)}, #{@requirement}]",
          String.replace("[#{@requirement}]", "Returns a map", " "),
          String.replace("[#{@requirement}]", "Catalog.lookup/1", ""),
          String.replace("[#{@requirement}]", "Keep the input type", ""),
          "File.touch!(\"side_effect\")\n[#{@requirement}]"
        ] do
      File.write!(@manifest, source)

      assert [%{"status" => "fail", "evidence" => %{"findings" => [_ | _]}}] =
               Tune.run(only: "obligations")["objectives"]
    end

    refute File.exists?("side_effect")
    File.rm!(@manifest)
    assert Behavior.active?()
    assert [%{"status" => "fail"}] = Tune.run(only: "obligations")["objectives"]
    assert Practice.run(:obligations, [], command([])).status == :fail
  end

  @tag obligation: "plumbline.standard.I1", scenario: "duplicate"
  test "duplicate literal names and partially invalid declarations cannot earn a pass" do
    repeated = String.replace(@requirement, ~s|"struct" =>|, ~s|"map" =>|)
    File.write!(@manifest, "[#{repeated}]")
    assert [%{"status" => "fail"}] = Tune.run(only: "obligations")["objectives"]
    assert {[], _, [message]} = Behavior.load()
    assert message =~ "duplicate field or case name"

    File.write!(@manifest, "[#{String.trim(@requirement)}, #{@requirement}]")
    assert {[], _, ["duplicate obligation lookup.I1"]} = Behavior.load()

    File.write!(@manifest, "[#{String.trim(@requirement)}, %{}]")

    assert [%{"status" => "unverified", "evidence" => %{"findings" => [_]}}] =
             tune([event("map"), event("struct")])["objectives"]
  end

  @tag obligation: "plumbline.proofs.I1", scenario: "identity"
  test "a case retains its ID independently of a test name or execution order" do
    rows = [event("struct"), event("map")]
    report = tune(rows)
    assert report == tune(Enum.reverse(rows))
    assert report["behavior"]["status"] == "unprotected"
    assert [step] = report["objectives"]
    assert step["status"] == "pass"
    assert %{status: :pass, tests: 2} = Practice.run(:obligations, [], command(rows))
    assert [map, struct] = step["evidence"]["cases"]
    assert map["id"] == "lookup.I1/map"
    assert struct["expected"] == "Returns a struct"
    assert struct["test_id"] == "test struct"
    assert struct["file"] == @file_name

    renamed = tune([event("map"), %{event("struct") | id: "other name"}])
    assert [new] = renamed["objectives"]
    assert new["inventory"] == step["inventory"]
    assert new["required"] == step["required"]
  end

  @tag obligation: "plumbline.proofs.I1", scenario: "inconclusive"
  test "a different proof, a skip or an exception cannot establish conformance" do
    for {rows, expected} <- [
          {[], "missing"},
          {[%{event("struct") | file: "test/contracts/other_test.exs"}], "missing"},
          {[event("typo")], "missing"},
          {[event("struct"), %{event("struct") | id: "second"}], "duplicate"},
          {[event("struct", "excluded")], "excluded"},
          {[event("struct", "skip")], "skip"},
          {[event("struct", "exception")], "unverified"}
        ] do
      events = [event("map") | rows]
      assert [%{"status" => "unverified", "gap" => 1} = step] = tune(events)["objectives"]
      assert [%{"status" => "pass"}, %{"status" => ^expected}] = step["evidence"]["cases"]
      assert Practice.run(:obligations, [], command(events)).status == :fail
    end

    assert [%{"status" => "unverified"}] =
             tune([event("map"), event("struct"), event("typo")])["objectives"]

    assert %{status: :fail, tests: 2} =
             Practice.run(:obligations, [], command([event("map"), event("struct", "exception")]))
  end

  @tag obligation: "plumbline.proofs.I1", scenario: "absent_suite"
  test "missing test files never cause the full test suite to run" do
    File.rm!(@file_name)
    assert [%{"status" => "unverified", "counts" => %{"missing" => 2}}] = tune([])["objectives"]
    assert %{status: :fail, tests: 0} = Practice.run(:obligations, [], command([]))
  end

  @tag obligation: "plumbline.tune.I1", scenario: "equal_totals"
  test "a regression stays visible when the same number of cases pass" do
    base = tune([event("map"), event("struct", "assertion")])
    File.write!("base.json", JSON.encode!(base))
    File.write!("README.md", "implementation change")

    assert [step] =
             tune([event("map", "assertion"), event("struct")], against: "base.json")[
               "objectives"
             ]

    assert step["status"] == "fail"
    assert step["delta"] == 0
    assert step["preservation"] == %{"status" => "fail", "regressions" => ["lookup.I1/map"]}

    assert step["cases"]["transitions"] == [
             %{"id" => "lookup.I1/map", "from" => "pass", "to" => "fail"},
             %{"id" => "lookup.I1/struct", "from" => "fail", "to" => "pass"}
           ]

    assert [partial] =
             tune([event("map", "exception"), event("struct")], against: "base.json")[
               "objectives"
             ]

    assert partial["preservation"]["status"] == "unverified"
    assert is_nil(partial["delta"])
  end

  @tag obligation: "plumbline.tune.I1", scenario: "fixture_change"
  test "editing the approved fixtures invalidates comparisons and prevents completion" do
    rows = [event("map"), event("struct")]
    File.write!(".formatter.exs", "[]")
    File.write!("test/plumbline/behavior/fixture.json", "{}")
    digest = Behavior.contracts(nil).digest

    File.write!(
      "test/plumbline/standard.lock",
      "plumbline 1\nthrough build\nbehavior #{digest}\n"
    )

    base = Tune.run(command: command(rows))
    assert base["complete"]
    assert base["behavior"]["status"] == "protected"
    File.write!("base.json", JSON.encode!(base))

    File.write!("test/plumbline/behavior/fixture.json", "[]")
    changed = Tune.run(command: command(rows), against: "base.json")
    assert changed["behavior"]["status"] == "changed"
    refute changed["complete"]
    assert changed["comparison"]["status"] == "incomparable"
    refute Tune.run(command: command(rows))["complete"]
    assert File.read!("test/plumbline/standard.lock") =~ digest
  end

  @tag obligation: "plumbline.proofs.I1", scenario: "covenant"
  test "named and Covenant obligations use separate bindings" do
    File.mkdir_p!("test/contracts")
    declaration = "test/contracts/other.obligations.md"
    text = "---\nmodules:\n  - Other\n---\n### other.I1\n- **must:** Preserve aliases.\n"
    File.write!(declaration, text)
    rows = [event("map"), event("struct")]
    assert [%{"status" => "unverified"}] = tune(rows)["objectives"]

    covenant =
      %{event("other") | file: "test/contracts/test.exs", obligation: "other.I1"}
      |> Map.delete(:scenario)

    assert [%{"status" => "pass"}] = tune([covenant | rows])["objectives"]
    assert Practice.run(:obligations, ["lookup.I1"], command([covenant | rows])).status == :pass
    File.write!(declaration, String.replace(text, "other.I1", "lookup.I1"))
    assert [%{"status" => "fail"}] = Tune.run(only: "obligations")["objectives"]
    assert Practice.run(:obligations, [], command(rows)).status == :fail
  end

  defp tune(rows, opts \\ []),
    do: Tune.run([only: "obligation_tests", command: command(rows)] ++ opts)

  defp event(scenario, outcome \\ "pass") do
    row = %{
      id: "test " <> scenario,
      file: @file_name,
      name: scenario,
      line: 15,
      obligation: "lookup.I1",
      scenario: scenario,
      status: outcome
    }

    if outcome in ~w(assertion exception),
      do: Map.merge(row, %{status: "fail", failure: outcome}),
      else: row
  end

  defp command(rows) do
    fn
      "mix", ["credo" | _], _ ->
        {~s({"issues":[]}), 0}

      "mix", ["plumbline.coverage", "90", "--detail"], _ ->
        {~s(PLUMBLINE_COVERAGE {"total":10,"covered":10}\n| 100.00% | Total |\n), 0}

      "mix", [task | _], _ when task in ~w(compile format xref doctor dialyzer) ->
        {"", 0}

      "mix", ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All" | paths], _ ->
        assert paths in [[], [@file_name], ["test/contracts", @file_name]]
        events = Enum.map_join(rows, "", &("PLUMBLINE_TEST " <> JSON.encode!(&1) <> "\n"))
        code = if Enum.any?(rows, &(&1.status == "fail")), do: 2, else: 0
        {events <> "PLUMBLINE_SUITE #{length(rows)}\n", code}
    end
  end
end
