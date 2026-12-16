defmodule Plumbline.TuneTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Plumbline.Evidence
  alias Plumbline.Tune

  @moduletag :tmp_dir
  @script Path.expand("../../experiments/llmdb_lookup.exs", __DIR__)
  @proof "test/contracts/proofs/lookup_contract_test.exs"
  @fixture "test/support/llm_db/contract_fixture.ex"
  @declaration "test/contracts/llmdb/lookup.obligations.md"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)

    for file <- [@declaration, @fixture, @proof], do: File.mkdir_p!(Path.dirname(file))
    File.write!(@proof, "# original assertion")
    File.write!(@fixture, "# fixture")

    File.write!(
      ".plumbline.exs",
      ~s|[obligations: [enabled: true, required: ["llmdb.lookup.I1"]]]|
    )

    File.write!(@declaration, """
    ---
    modules:
      - Demo
    ---
    ### llmdb.lookup.I1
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
             ~w(tests credo obligations obligation_tests)

    assert Enum.map(report["objectives"], & &1["order"]) == [1, 2, 3, 4]
    for row <- report["objectives"], do: assert(is_nil(row["delta"]))

    assert [%{"counts" => %{"pass" => 1}, "evidence" => %{"cases" => []}} | _] =
             report["objectives"]

    assert List.last(report["objectives"])["required"] == ["llmdb.lookup.I1"]

    save(report)
    repeated = Tune.run(command: command(), against: "base.json")
    assert repeated["comparison"]["status"] == "comparable"
    for row <- repeated["objectives"], do: assert(row["delta"] == 0)
    assert Tune.run(command: command()) == report
    assert Evidence.snapshot() == initial
    refute File.exists?("test/plumbline/standard.lock")
    refute File.exists?("cover")
  end

  test "one JSON document on stdout and no overall verdict for a focused step" do
    output = capture_io(fn -> Mix.Tasks.Plumbline.Tune.run(~w(--agent --only obligations)) end)
    data = JSON.decode!(output)
    assert data["complete"] == nil
    assert [%{"current" => 0, "status" => "pass", "order" => 3}] = data["objectives"]
    refute output =~ "recommended"
    assert_raise Mix.Error, fn -> Mix.Tasks.Plumbline.Tune.run([]) end
    assert_raise Mix.Error, fn -> Tune.run(only: "unregistered") end
  end

  test "a lost detection cannot hide behind a passing test count" do
    challenge("detected")
    original = Tune.run(command: command(), challenge: "challenge.json")
    assert original["complete"]
    save(original)

    File.write!(@proof, "# removed assertion")
    challenge("survived")
    report = Tune.run(only: "defect_detection", challenge: "challenge.json", against: "base.json")
    assert report["comparison"]["verifiers_changed"]
    assert report["comparison"]["status"] == "comparable"

    assert [
             %{
               "current" => 0,
               "baseline" => 1,
               "delta" => -1,
               "gap" => 1,
               "status" => "fail",
               "direction" => "maximize"
             }
           ] = report["objectives"]
  end

  test "stale, calibration, missing and inconclusive challenge inputs never pass" do
    assert [%{"status" => "unverified"}] = Tune.run(only: "defect_detection")["objectives"]

    for override <- [
          %{"snapshot" => "stale"},
          %{"calibration" => true},
          %{"result" => "unverified"},
          %{"fixture_digest" => Evidence.digest("another fixture")},
          %{"obligation_revision" => Evidence.digest("another obligation")},
          %{"challenge_digest" => nil}
        ] do
      challenge("detected", override)
      report = Tune.run(only: "defect_detection", challenge: "challenge.json")
      assert [%{"current" => nil, "gap" => nil, "status" => "unverified"}] = report["objectives"]
    end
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
    assert [test, credo | _] = report["objectives"]
    assert test["incomparable"] == ["policy", "verifiers", "inventory"]
    assert test["cases"] == %{"added" => ["other"], "removed" => ["lookup"]}
    assert credo["incomparable"] == ["missing_step"]
    assert is_nil(test["delta"])
  end

  test "an inconsistent rerun cannot establish completion" do
    Tune.run(command: command([1])) |> save()
    report = Tune.run(command: command(), against: "base.json")
    refute report["complete"]

    assert %{"status" => "unverified", "incomparable" => ["conflicting_evidence"]} =
             Enum.at(report["objectives"], 1)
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
          obligation: "llmdb.lookup.I1"
        }

        {"PLUMBLINE_TEST " <> JSON.encode!(test) <> "\nPLUMBLINE_SUITE 1\n", 0}

      "mix", ["credo" | _], _ ->
        issues =
          for i <- List.wrap(input),
              is_integer(i),
              do: %{check: "Rule", filename: "lib/main.ex", line_no: i, message: "issue #{i}"}

        {JSON.encode!(%{issues: issues}), 0}
    end
  end

  defp save(report), do: File.write!("base.json", JSON.encode!(report))

  defp digest(file), do: Base.encode16(:crypto.hash(:sha256, File.read!(file)))

  defp challenge(result, override \\ %{}) do
    record = %{
      "snapshot" => Evidence.snapshot(),
      "defect" => "lookup.exact_follows_alias",
      "obligation" => "llmdb.lookup.I1",
      "proof" => @proof,
      "result" => result,
      "calibration" => false,
      "challenge_digest" => digest(@script),
      "obligation_revision" => digest(@declaration),
      "fixture_digest" => digest(@fixture)
    }

    File.write!("challenge.json", JSON.encode!(Map.merge(record, override)))
  end
end
