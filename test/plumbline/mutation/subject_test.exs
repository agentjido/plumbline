defmodule Plumbline.Mutation.SubjectTest do
  use ExUnit.Case

  alias Plumbline.Contract.{Context, Observation}
  alias Plumbline.Mutation.Subject
  alias Plumbline.Plugins.{Inventory, Obligations, Practice, TestEvidence}
  alias Plumbline.TestEvents
  alias Plumbline.Tune.Project
  import ExUnit.CaptureIO

  @moduletag :tmp_dir
  @native_path "test/plumbline/behavior/band_test.exs"
  @contract "test/contracts/app/band.obligations.md"
  @proof "test/contracts/proofs/price_test.exs"

  setup %{tmp_dir: dir} do
    root = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(root) end)
    File.mkdir_p!(Path.dirname(@contract))
    File.mkdir_p!(Path.dirname(@proof))
    File.mkdir_p!(Path.dirname(@native_path))
    :ok
  end

  defp native(boundary \\ "Price.band/1 and Host.Price.get/2") do
    File.touch!(@native_path)

    File.write!("test/plumbline/standard.exs", """
    [
      %Plumbline.Standard.Requirement{
        id: "app.band.I2", must: "Return the short band.", boundary: "#{boundary}"
      }
    ]
    """)
  end

  defp contract do
    File.write!(@contract, """
    ---
    modules: [Price]
    ---
    ### app.band.I1
    - **scope:** `Price.band/1`
    - **must:** Select a band.
    ### app.band.I3
    - **must:** Reject gaps.
    ### app.band.I4
    - **status:** retired
    """)
  end

  defp event(name, file, obligation, scenario \\ nil) do
    tags = %{file: file, line: 7, obligation: obligation, scenario: scenario}
    test = %{module: PriceTest, name: name, state: nil, tags: tags}
    output = capture_io(fn -> TestEvents.handle_cast({:test_finished, test}, :all) end)
    "PLUMBLINE_TEST " <> row = output
    JSON.decode!(row)
  end

  test "one native declaration needs only an ordinary tagged test" do
    native()
    scope = Obligations.resolve([])
    assert scope.issues == []
    assert Obligations.proof_ids(scope) == ["app.band.I2"]
    assert [%{modules: ["Price", "Host.Price"]}] = Obligations.entries(scope)
    row = event(:boundary, @native_path, "app.band.I2")
    proofs = Obligations.proofs(scope, [row])

    assert [%{"status" => "pass", "id" => "app.band.I2", "test_id" => "PriceTest.boundary"}] =
             proofs.cases

    assert [%{"status" => "missing"}] = Obligations.proofs(scope, []).cases
    assert [%{"status" => "duplicate"}] = Obligations.proofs(scope, [row, row]).cases

    assert [%{"status" => "missing"}] =
             Obligations.proofs(scope, [Map.put(row, "scenario", "wrong")]).cases

    for invalid <- ["", " space", :typo, [], 1] do
      bad = event(:extra, @native_path, "app.band.I2", invalid)
      refute Map.has_key?(bad, "scenario")
      stream = "PLUMBLINE_TEST " <> JSON.encode!(bad) <> "\nPLUMBLINE_SUITE 1\n"
      assert {:ok, [%{"invalid_scenario" => true}] = rows} = TestEvidence.events(stream, 0)
      assert %{status: :partial} = Obligations.proofs(scope, rows)
    end

    assert [group] = Subject.select!(scope, proofs, [], [])
    assert group["reviews"] == "test/plumbline/app.band.I2.survivors.json"

    assert group["tests"] == %{
             "PriceTest.boundary" => %{
               "file" => @native_path,
               "line" => 7,
               "obligations" => ["app.band.I2"]
             }
           }

    assert group["seed"] == 0
    assert group["timeout_ms"] == 3000
    refute group["limited"]

    assert %{steps: [_, %{required_cases: ["app.band.I2"]}]} =
             Project.for_project([], only: "obligation_tests")
  end

  test "control files must be local and separate from the approved proof" do
    native()
    scope = Obligations.resolve([])
    proofs = Obligations.proofs(scope, [event(:boundary, @native_path, "app.band.I2")])
    File.touch!("test/other_test.exs")
    File.touch!(@proof)
    opts = [control: "test/other_test.exs", control: @proof, control: @proof]
    assert [group] = Subject.select!(scope, proofs, [], opts)
    assert group["controls"] == [@proof, "test/other_test.exs"]
    refute group["limited"]

    for path <- [
          @native_path,
          "../other_test.exs",
          "test/absent_test.exs",
          "mix.exs",
          Path.expand(@proof)
        ] do
      assert_raise Mix.Error, ~r/--control/, fn ->
        Subject.select!(scope, proofs, [], control: path)
      end
    end

    assert_raise Mix.Error, ~r/without --macros/, fn ->
      Subject.select!(scope, proofs, [], [macros: true] ++ opts)
    end
  end

  test "existing Markdown activates verification without an external dependency" do
    contract()
    assert Inventory.contracts?()
    plan = Practice.entries([{:obligations, "default", nil, false}], Context.current())
    assert [{:obligations, "test/contracts", spec}] = plan
    scope = spec.settings.scope
    assert Obligations.ids(scope) == ~w(app.band.I1 app.band.I3)
    row = event(:price, @proof, ~w(app.band.I1 app.band.I3))
    observation = Obligations.proofs(scope, [row])
    assert %{status: :complete, metrics: %{executed: 1, missing: 0}} = observation

    assert Enum.map(observation.cases, & &1["id"]) ==
             ~w(PriceTest.price/app.band.I1 PriceTest.price/app.band.I3)

    for proof <- observation.cases, do: assert(proof["test_id"] == "PriceTest.price")
    assert %{steps: [_, step]} = Project.for_project(plan, only: "obligation_tests")
    assert %{"status" => "pass"} = Project.assess(step, observation)

    assert %{"status" => "unverified"} =
             Project.assess(step, %{observation | cases: Enum.take(observation.cases, 1)})

    assert [group] = Subject.select!(scope, observation, [], [])
    assert group["component"] == "app.band"
    assert group["reviews"] == "test/contracts/app/band.survivors.json"
    assert group["modules"] == ["Price"]
    assert group["tests"]["PriceTest.price"]["obligations"] == ~w(app.band.I1 app.band.I3)

    for id <- ["app.band.I4", "wrong", ["app.band.I1", "app.band.I1"], :wrong, 23, %{}] do
      bad = event(:extra, @proof, id)

      assert %{status: :partial, findings: [%{message: "Undeclared obligation" <> _}]} =
               Obligations.proofs(scope, [row, bad])
    end

    assert %{status: :partial, findings: [%{message: "Missing obligation" <> _}]} =
             Obligations.proofs(scope, [row, event(:other, @proof, nil)])

    ordinary = event(:other, "test/contracts/smoke_test.exs", nil)
    assert %{findings: []} = Obligations.proofs(scope, [row, ordinary])
  end

  test "ambiguous declarations cannot retire an ID or change the promise" do
    contract()
    File.write!(@contract, "- **status:** active\n", [:append])
    File.write!(@contract, "### app.band.I5\n- **must:** X\n- **status:** unknown\n", [:append])
    File.write!(@contract, "### app.band.I6\n- **must:** X\n- **kind:** exception\n", [:append])
    File.write!(@contract, "### app.band.I7\n- **must:** X\n- **must:** Y\n", [:append])
    assert [duplicate, unknown, exception, must] = Obligations.resolve([]).issues
    assert duplicate =~ "app.band.I4 repeats"
    assert unknown =~ "app.band.I5 needs an active or retired status"
    assert exception =~ "app.band.I6 needs a testable kind"
    assert must =~ "app.band.I7 repeats"
  end

  test "a shared proof covers both IDs but cannot replace a named scenario" do
    contract()
    File.touch!(@native_path)

    File.write!("test/plumbline/standard.exs", """
    [
      %Plumbline.Standard.Requirement{
        id: "app.band.I2", must: "Respect the boundary.", boundary: "Price.band/1",
        cases: %{"at" => "Return short.", "above" => "Return long."}
      }
    ]
    """)

    %{obligations: scope, steps: [_, step]} = Project.for_project([], only: "obligation_tests")
    shared = event(:shared, @proof, ~w(app.band.I1 app.band.I3))
    at = event(:at, @native_path, "app.band.I2", "at")
    above = event(:above, @native_path, "app.band.I2", "above")
    assert step.required_cases == ~w(app.band.I1 app.band.I2/above app.band.I2/at app.band.I3)

    complete = Obligations.proofs(scope, [shared, at, above])
    assert %{"status" => "pass"} = Project.assess(step, complete)

    for rows <- [[shared, at], [shared, above], [at, above]] do
      incomplete = Obligations.proofs(scope, rows)
      assert %{"status" => "unverified"} = Project.assess(step, incomplete)
    end
  end

  test "the native and Markdown declarations for the same feature stay separate" do
    native()
    contract()
    scope = Obligations.resolve([])

    rows = [
      event(:native, @native_path, "app.band.I2"),
      event(:legacy, @proof, ~w(app.band.I1 app.band.I3))
    ]

    proofs = Obligations.proofs(scope, rows)
    assert [first, second] = Subject.select!(scope, proofs, [], [])
    assert first["ids"] == ~w(app.band.I1 app.band.I3)
    assert second["ids"] == ["app.band.I2"]

    opts = [
      module: "Price",
      only: "m001,m002",
      only: "m002",
      seed: 12,
      timeout: 90,
      macros: true,
      caller: "lib/client.ex"
    ]

    assert [selected] = Subject.select!(scope, proofs, ["app.band.I2"], opts)

    assert %{
             "modules" => ["Price"],
             "only" => ["m001", "m002"],
             "seed" => 12,
             "timeout_ms" => 90,
             "limited" => true,
             "macros" => true,
             "callers" => ["lib/client.ex"]
           } = selected

    assert_raise Mix.Error, ~r/Select one group/, fn ->
      Subject.select!(scope, proofs, [], opts)
    end

    assert_raise Mix.Error, ~r/Available groups/, fn ->
      Subject.select!(scope, proofs, ["bad"], [])
    end
  end

  test "invalid declarations, missing tests and unsafe names cannot start workers" do
    native("lower bound")
    scope = Obligations.resolve([])

    assert_raise Mix.Error, ~r/Specify --module/, fn ->
      Subject.select!(scope, %Observation{}, [], [])
    end

    assert_raise Mix.Error, ~r/No clean test/, fn ->
      Subject.select!(scope, %Observation{}, [], module: "Band")
    end

    assert_raise Mix.Error, ~r/Fix the declarations/, fn ->
      Subject.select!(scope, Obligations.proofs(scope, []), [], [])
    end

    contract()
    File.rename!(@contract, "test/contracts/app/invalid name.obligations.md")

    assert_raise Mix.Error, ~r/unambiguous/, fn ->
      Subject.select!(Obligations.resolve([]), %Observation{}, ["app.invalid name"], [])
    end
  end
end
