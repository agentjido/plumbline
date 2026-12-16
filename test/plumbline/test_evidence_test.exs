defmodule Plumbline.TestEvidenceTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Plumbline.Plugins.TestEvidence
  alias Plumbline.TestEvents.All

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
  end

  test "a declared obligation and a passing proof are separate measurements" do
    assert %{metrics: %{issues: 1}} = TestEvidence.measure(:obligations)
    assert %{status: :partial} = TestEvidence.measure(:obligation_tests)
    assert %{metrics: %{missing: 1}} = TestEvidence.measure(:obligation_tests, ["I1"])

    declare(["I1"])
    assert %{metrics: %{issues: 0}} = TestEvidence.measure(:obligations)

    assert %{metrics: %{issues: 1}, cases: [_, %{"id" => "I2", "status" => "missing"}]} =
             TestEvidence.measure(:obligations, ["I2"])

    assert %{status: :complete, metrics: %{missing: 0}} =
             TestEvidence.measure(:obligation_tests, [], events([{:pass, "I1", nil}]))
  end

  test "each Covenant proof uses only its own section, even when a test or scope is missing" do
    File.mkdir_p!("test/contracts")

    File.write!("test/contracts/demo.obligations.md", """
    ---
    modules:
      - Demo
    ---
    ### I1
    - **scope:** Demo.lookup/1
      and Demo.lookup/2
      - **target:** Demo
    - **must:** Reject aliases.
      - **kind:** functional
    ### I2
    - **must:** Keep the canonical ID.
    """)

    result = TestEvidence.measure(:obligation_tests, [], events([{:pass, "I2", nil}]))

    assert [missing, passed] = result.cases
    assert missing["status"] == "missing"
    assert missing["boundary"] == "Demo.lookup/1 and Demo.lookup/2"
    assert missing["expected"] == "Reject aliases."

    assert %{"boundary" => nil, "expected" => "Keep the canonical ID.", "status" => "pass"} =
             passed
  end

  test "one passing proof cannot hide a failed or unexecuted proof for the same ID" do
    declare(~w(I1 I2 I3 I4))

    rows = [
      {:passes, "I1", nil},
      {:other, "unrelated", nil},
      {:skipped, "I2", {:skipped, "later"}},
      {:offline, "I3", {:excluded, "live"}},
      {:fails, "I1", {:failed, [{:error, %ExUnit.AssertionError{}, []}]}}
    ]

    result = TestEvidence.measure(:obligation_tests, [], events(rows, 2))
    assert result.status == :partial
    assert result.metrics == %{missing: 4, executed: 3}
    assert Enum.map(result.cases, & &1["status"]) == ~w(fail pass skip excluded missing)
    assert result == TestEvidence.measure(:obligation_tests, [], events(Enum.reverse(rows), 2))

    assert result == TestEvidence.measure(:obligation_tests, ["I1"], events(rows, 2))
    declare(["I1"])
    observed = TestEvidence.measure(:obligation_tests, ["I1"], events(rows, 2))
    assert observed.status == :complete
    assert observed.metrics == %{missing: 1, executed: 3}
    assert [%{id: "Demo.fails", file: "test/example.exs", line: 7}] = observed.findings
  end

  test "actual suite failures are measurable, skipped or empty suites are incomplete" do
    skipped = [{:skip, nil, {:skipped, "later"}}]
    assert %{status: :partial} = TestEvidence.measure(:tests, [], events([]))
    assert %{status: :partial} = TestEvidence.measure(:tests, [], events(skipped))

    command = events([{:bad, nil, {:failed, []}}, {:good, nil, nil} | skipped], 2)

    assert %{status: :complete, metrics: %{failures: 1}} =
             TestEvidence.measure(:tests, [], command)
  end

  test "a module setup error leaves the proof unverified" do
    declare(["I1"])
    command = events([{:invalid, "I1", {:invalid, Demo}}], 2)
    assert %{status: :partial} = TestEvidence.measure(:tests, [], command)

    assert %{status: :partial, metrics: %{missing: 1}, cases: [%{"status" => "unverified"}]} =
             TestEvidence.measure(:obligation_tests, [], command)
  end

  test "invalid records or unexplained command failures cannot pass or leak output" do
    for response <- [
          {"PLUMBLINE_TEST secret\nPLUMBLINE_SUITE 1", 0},
          {"secret\nPLUMBLINE_SUITE 0", 1}
        ] do
      result = TestEvidence.measure(:tests, [], fn _, _, _ -> response end)
      assert result.status == :error
      refute inspect(result) =~ "secret"
    end
  end

  test "a single final record must account for each unique test" do
    declare(["I1"])
    row = {:pass, "I1", nil}
    [test, marker] = String.split(stream([row]), "\n", trim: true)
    assert marker == "PLUMBLINE_SUITE 1"

    for bad <- [[test], [marker, test], [test, marker, marker], [test, "PLUMBLINE_SUITE 2"]] do
      assert %{status: :error} =
               TestEvidence.measure(:obligation_tests, [], fn _, _, _ ->
                 {Enum.join(bad, "\n"), 0}
               end)
    end

    assert %{status: :error, findings: ["Duplicate ExUnit case ID"]} =
             TestEvidence.measure(:tests, [], events([row, row]))
  end

  defp declare(ids) do
    File.mkdir_p!("test/contracts")
    sections = Enum.map(ids, &"### #{&1}\n- **must:** reject the alias\n")

    File.write!("test/contracts/demo.obligations.md", ["---\nmodules:\n  - Demo\n---\n", sections])
  end

  defp events(rows, code \\ 0) do
    fn "mix", ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All" | paths], opts ->
      assert paths in [[], ["test/contracts"]]
      assert {"MIX_ENV", "test"} in opts[:env]
      {stream(rows), code}
    end
  end

  defp stream(rows) do
    capture_io(fn ->
      {:ok, initial} = All.init([])
      {:noreply, initial} = All.handle_cast({:suite_started, []}, initial)

      count =
        Enum.reduce(rows, initial, fn {name, id, status}, state ->
          tags = %{file: "test/example.exs", line: 7, obligation: id}
          test = %{name: name, module: Demo, tags: tags, state: status}
          {:noreply, next} = All.handle_cast({:test_finished, test}, state)
          next
        end)

      All.handle_cast({:suite_finished, %{}}, count)
    end)
  end
end
