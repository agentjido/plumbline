defmodule Plumbline.TuneTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Plumbline.Evidence
  alias Plumbline.Tune

  @moduletag :tmp_dir
  @proof "test/contracts/proofs/lookup_contract_test.exs"
  @fixture "test/support/demo/contract_fixture.ex"
  @declaration "test/contracts/demo/lookup.obligations.md"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)

    for file <- [@declaration, @fixture, @proof], do: File.mkdir_p!(Path.dirname(file))
    File.write!(".formatter.exs", "[]")
    File.write!(@proof, "# original assertion")
    File.write!(@fixture, "# fixture")

    File.write!(
      ".plumbline.exs",
      ~s|[obligations: [enabled: true, required: ["demo.lookup.I1"]]]|
    )

    File.write!(@declaration, """
    ---
    modules:
      - Demo
    ---
    ### demo.lookup.I1
    - **must:** reject an alias
    """)

    :ok
  end

  test "ordered measurements are stable, read-only, and independent of CI and history" do
    initial = Evidence.snapshot()
    report = Tune.run(command: command())
    assert report == Tune.run(command: command())
    assert report["complete"]
    assert report["comparison"] == %{"status" => "none", "baseline" => nil}

    assert Enum.map(report["objectives"], & &1["id"]) ==
             ~w(compile format xref credo plumbline_credo tests coverage doctor dialyzer obligations obligation_tests)

    assert Enum.map(report["objectives"], & &1["order"]) == Enum.to_list(1..11)
    for row <- report["objectives"], do: assert(is_nil(row["delta"]))

    assert %{"counts" => %{"pass" => 1}, "evidence" => %{"cases" => []}} =
             objective(report, "tests")

    assert List.last(report["objectives"])["required"] == ["demo.lookup.I1"]

    save(report)
    repeated = Tune.run(command: command(), against: "base.json")
    assert repeated["comparison"]["status"] == "comparable"
    for row <- repeated["objectives"], do: assert(row["delta"] == 0)
    assert Tune.run(command: command()) == report
    assert Evidence.snapshot() == initial
    refute File.exists?("test/plumbline/standard.lock")
    refute File.exists?("cover/plumbline-run.json")
  end

  test "one JSON document on stdout and no overall verdict for a focused step" do
    output = capture_io(fn -> Mix.Tasks.Plumbline.Tune.run(~w(--agent --only obligations)) end)
    data = JSON.decode!(output)
    assert data["complete"] == nil
    assert [%{"current" => 0, "status" => "pass", "order" => 10}] = data["objectives"]
    refute output =~ "recommended"
    assert_raise Mix.Error, fn -> Mix.Tasks.Plumbline.Tune.run([]) end
    assert_raise Mix.Error, fn -> Tune.run(only: "unregistered") end
    assert_raise Mix.Error, fn -> Tune.run(through: "invented") end
    assert_raise Mix.Error, fn -> Tune.run(through: "build", only: "compile") end
  end

  test "Covenant and native evidence share a boundary and keep their own promises" do
    File.write!(@declaration, """
    ---
    modules:
      - Demo
    ---
    ### demo.lookup.I1 — Exact lookup
    - **scope:** `Demo.lookup/1`
    - **must:** Reject an alias
      with `:not_found`.
    - **kind:** functional
    """)

    File.mkdir_p!("test/plumbline")

    File.write!("test/plumbline/standard.exs", """
    [%Plumbline.Standard.Requirement{
      id: "demo.lookup.I2", boundary: "Demo.lookup/1", must: "Accept a canonical ID.",
      cases: %{"canonical" => "Return the matching row."}
    }]
    """)

    assert [step] = Tune.run(only: "obligations")["objectives"]
    assert step["status"] == "pass"

    [covenant, native] = step["evidence"]["cases"]
    assert covenant["id"] == "demo.lookup.I1"
    assert covenant["boundary"] == "Demo.lookup/1"
    assert covenant["must"] == "Reject an alias with `:not_found`."
    assert native["id"] == "demo.lookup.I2"
    assert native["boundary"] == covenant["boundary"]
    assert native["must"] == "Accept a canonical ID."

    assert [proofs] = Tune.run(only: "obligation_tests", command: command())["objectives"]
    assert proofs["status"] == "unverified"

    [missing, passed] = proofs["evidence"]["cases"]
    assert missing["status"] == "missing"
    assert missing["obligation"] == native["id"]
    assert missing["boundary"] == native["boundary"]
    assert missing["expected"] == "Return the matching row."
    assert passed["status"] == "pass"
    assert passed["obligation"] == covenant["id"]
    assert passed["boundary"] == covenant["boundary"]
    assert passed["expected"] == covenant["must"]
  end

  test "Readable keeps standalone requirements and never claims full completion" do
    File.write!(".plumbline.exs", "[performance: true, obligations: true]")
    report = Tune.run(through: "readable", command: command())
    assert report["target_met"]
    assert is_nil(report["complete"])

    assert Enum.map(report["objectives"], & &1["id"]) ==
             ~w(compile format xref credo plumbline_credo tests obligations obligation_tests performance)

    failing = fn
      "mix", ["plumbline.step", "performance" | _], _ -> {"", 1}
      exe, args, opts -> command().(exe, args, opts)
    end

    refute Tune.run(through: "build", command: failing)["target_met"]
    File.write!(".plumbline.exs", "[credo: [strict: false]]")
    refute Tune.run(through: "readable", command: command())["target_met"]
    assert Tune.run(through: "build", command: command())["target_met"]
  end

  test "a clean Credo report cannot hide low coverage or missing coverage evidence" do
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough tested\ncoverage 96\n")
    report = Tune.run(command: command())
    refute report["complete"]

    assert %{"target" => 96, "current" => 94.0, "gap" => 2.0, "status" => "fail"} =
             objective(report, "coverage")

    assert objective(report, "coverage")["evidence"]["metrics"]["total"] == 100

    missing = Tune.run(only: "coverage", command: fn _, _, _ -> {"", 1} end)
    assert [%{"status" => "unverified", "current" => nil}] = missing["objectives"]

    failed = fn exe, args, opts ->
      {output, _} = command().(exe, args, opts)
      {output, 1}
    end

    File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough build\n")
    assert [%{"status" => "fail"}] = Tune.run(only: "coverage", command: failed)["objectives"]
  end

  test "Credo can measure edits to test support while tests keep the fixture fixed" do
    Tune.run(command: command([1])) |> save()
    File.write!(@fixture, "# renamed alias")
    report = Tune.run(command: command(), against: "base.json")
    assert objective(report, "credo")["delta"] == -1
    assert objective(report, "tests")["incomparable"] == ["fixtures"]
    assert objective(report, "obligations")["delta"] == 0
    File.write!(".plumbline.exs", "[credo: [strict: false], obligations: true]")
    [row] = Tune.run(only: "credo", command: command(), against: "base.json")["objectives"]
    assert row["incomparable"] == ["objective"]
    assert row["reason"] == "nonstandard_settings"
  end

  test "dropping a standalone check cannot imply completion against a full baseline" do
    File.write!(".plumbline.exs", "[performance: true, obligations: true]")
    Tune.run(command: command()) |> save()
    File.write!(".plumbline.exs", "[performance: false, obligations: true]")
    report = Tune.run(command: command(), against: "base.json")
    refute report["complete"]
    assert report["comparison"]["removed"] == ["performance"]
    assert objective(report, "credo")["delta"] == 0
  end

  test "a summary detects a changed inventory without claiming to know omitted IDs" do
    Tune.run(command: command()) |> save()
    File.write!("README.md", "edited")
    report = Tune.run(only: "tests", against: "base.json", command: command("replacement"))

    assert [%{"delta" => nil, "incomparable" => ["inventory"], "cases" => nil}] =
             report["objectives"]
  end

  test "a skipped proof is unverified and a failing proof is a violation" do
    for {status, expected} <- [{"skip", "unverified"}, {"fail", "fail"}] do
      command = fn executable, args, opts ->
        {out, _} = command().(executable, args, opts)
        out = String.replace(out, "pass", status)

        if status == "fail",
          do:
            {String.replace(out, ~s|"status":"fail"|, ~s|"status":"fail","failure":"assertion"|),
             2},
          else: {out, 0}
      end

      assert [%{"current" => 1, "status" => ^expected}] =
               Tune.run(only: "obligation_tests", command: command)["objectives"]
    end
  end

  test "Credo deltas retain individual findings across edits and across equal counts" do
    Tune.run(only: "credo", command: command([1, 2])) |> save()
    File.write!("README.md", "edited")

    assert [row] =
             Tune.run(only: "credo", command: command([2]), against: "base.json")["objectives"]

    assert %{"current" => 1, "gap" => 1, "delta" => -1, "status" => "fail"} = row

    assert row["preservation"] == %{"status" => "pass", "regressions" => []}

    assert [reduced] =
             Tune.run(only: "credo", command: command([3]), against: "base.json")["objectives"]

    assert reduced["delta"] == -1
    assert %{"status" => "fail", "regressions" => [id]} = reduced["preservation"]
    assert [id] == reduced["findings"]["added"]

    assert [same] =
             Tune.run(only: "credo", command: command([2, 3]), against: "base.json")["objectives"]

    assert same["delta"] == 0
    assert %{"added" => [_], "removed" => [_]} = same["findings"]
  end

  test "incomparable settings, missing steps and changed verifiers suppress deltas" do
    Tune.run(only: "tests", command: command()) |> save()
    File.write!("test/example_test.exs", "# new test")
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough build\n")
    report = Tune.run(against: "base.json", command: command("other"))
    assert report["comparison"]["status"] == "incomparable"
    test = objective(report, "tests")
    credo = objective(report, "credo")
    assert test["incomparable"] == ["verifiers", "inventory"]
    assert test["cases"] == %{"added" => ["other"], "removed" => ["lookup"]}
    assert credo["incomparable"] == ["missing_step"]
    assert is_nil(test["delta"])
  end

  test "an inconsistent rerun cannot establish completion" do
    Tune.run(command: command([1])) |> save()
    report = Tune.run(command: command(), against: "base.json")
    refute report["complete"]

    assert %{"status" => "unverified", "incomparable" => ["conflicting_evidence"]} =
             objective(report, "credo")
  end

  test "missing evidence cannot count as a zero or a pass" do
    File.write!(".plumbline.exs", "[credo: false]")
    assert [%{"current" => nil, "status" => "unverified"}] = Tune.run(only: "credo")["objectives"]
    File.rm!(@declaration)
    assert [%{"status" => "unverified"}] = Tune.run(only: "obligation_tests")["objectives"]
  end

  test "input changes and invalid comparisons fail closed" do
    command = fn _, _, _ ->
      File.write!("README.md", "changed during measurement")
      {"", 1}
    end

    assert_raise Mix.Error, ~r/changed/, fn -> Tune.run(only: "tests", command: command) end
    assert_raise Mix.Error, fn -> Tune.run(against: "absent") end
    save(%{})
    assert_raise Mix.Error, fn -> Tune.run(only: "obligations", against: "base.json") end
    report = Tune.run(only: "obligations")
    save(%{report | "objectives" => [%{"id" => "obligations"}]})
    assert_raise Mix.Error, fn -> Tune.run(only: "obligations", against: "base.json") end
  end

  defp command(input \\ []) do
    fn
      "mix", ["test" | _], _ ->
        id = if is_binary(input), do: input, else: "lookup"

        test = %{
          id: id,
          name: id,
          status: "pass",
          file: "test/demo_test.exs",
          line: 4,
          obligation: "demo.lookup.I1"
        }

        {"PLUMBLINE_TEST " <> JSON.encode!(test) <> "\nPLUMBLINE_SUITE 1\n", 0}

      "mix", ["credo" | _], _ ->
        issues =
          for i <- List.wrap(input),
              is_integer(i),
              do: %{check: "Rule", filename: "lib/main.ex", line_no: i, message: "issue #{i}"}

        {JSON.encode!(%{issues: issues}), 0}

      "mix", ["plumbline.coverage", _, "--detail"], _ ->
        {~s(PLUMBLINE_COVERAGE {"total":100,"covered":94}\n| 94.00% | Total |\n), 0}

      "mix", _, _ ->
        {"", 0}
    end
  end

  defp objective(report, id), do: Enum.find(report["objectives"], &(&1["id"] == id))

  defp save(report), do: File.write!("base.json", JSON.encode!(report))
end
