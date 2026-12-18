defmodule Plumbline.DefectChallengeTest do
  use ExUnit.Case

  alias Plumbline.Behavior
  alias Plumbline.Evidence
  alias Plumbline.Plugins.{DefectChallenge, Obligations}
  alias Plumbline.Tune

  @moduletag :tmp_dir
  @reference "test/fixtures/defect.json"
  @edit %{"file" => "lib/demo.ex", "from" => ":exact", "to" => ":alias"}
  @failure "assert :not_found = Demo.lookup(:short)"
  @failed %{"status" => "fail", "failure" => "assertion", "assertion" => @failure}
  @pass %{"status" => "pass"}

  setup %{tmp_dir: dir} = context do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)

    ref =
      Map.merge(declaration(context), %{
        "defect" => "demo.accepts_alias",
        "obligation" => "demo.lookup.I1",
        "test_id" => "DemoTest.test lookup",
        "script" => "test/fixtures/demo.exs",
        "fixture" => "test/fixtures/demo.json",
        "expected_failure" => @failure,
        "transformation" => @edit
      })

    write(@edit["file"], "lookup(:exact)")
    write(ref["script"], "# trusted runner")
    write(ref["fixture"], "{}")
    write(ref["proof"], @failure)
    write(@reference, JSON.encode!(ref))

    event = %{
      "id" => ref["test_id"],
      "name" => "test lookup",
      "file" => ref["proof"],
      "line" => 4,
      "status" => "pass",
      "obligation" => ref["obligation"],
      "scenario" => ref["scenario"]
    }

    %{ref: ref, event: event}
  end

  defp declaration(%{feature: true}) do
    path = "test/plumbline/behavior/lookup.feature"

    write(path, """
    @obligation:demo.lookup.I1
    Feature: Reject an alias
      @scenario:short
      Scenario: Short name
        Given a catalog with an alias
        When I request the short name
        Then the result is not found
    """)

    %{
      "declaration" => path,
      "proof" => "test/plumbline/behavior/lookup_test.exs",
      "scenario" => "short"
    }
  end

  defp declaration(%{native: true}) do
    path = "test/plumbline/standard.exs"

    write(path, """
    [%Plumbline.Standard.Requirement{
      id: "demo.lookup.I1", boundary: "Demo.lookup/1", must: "Reject an alias.",
      cases: %{"short" => "Return :not_found for :short."}
    }]
    """)

    %{
      "declaration" => path,
      "proof" => "test/plumbline/behavior/lookup_test.exs",
      "scenario" => "short"
    }
  end

  defp declaration(_) do
    path = "test/contracts/demo/lookup.obligations.md"
    write(path, "---\nmodules:\n  - Demo\n---\n### demo.lookup.I1\n- **must:** reject an alias\n")
    %{"declaration" => path, "proof" => "test/contracts/proofs/lookup_contract_test.exs"}
  end

  test "Covenant proof changes expose a survivor even when the clean test passes", context do
    compare_detection(context)
  end

  test "a defect comparison holds the implementation fixed", %{ref: ref, event: event} do
    write("base.json", JSON.encode!(tune(event, report(ref))))
    write(@edit["file"], "new_lookup(:exact)")
    result = tune(event, report(ref), against: "base.json")
    assert [%{"delta" => nil, "incomparable" => ["implementation"]}] = result["objectives"]
  end

  @tag :native
  test "a native proof can lose detection and change the protected behavior digest", context do
    digest = Behavior.contracts(nil).digest
    write("test/plumbline/standard.lock", "plumbline 1\nthrough build\nbehavior #{digest}\n")
    report = compare_detection(context)
    assert report["behavior"]["status"] == "changed"
  end

  @tag :feature
  test "a feature proof must refer to its own declaration", %{ref: ref, event: event} = context do
    wrong = %{ref | "declaration" => "test/plumbline/other.feature"}
    write(wrong["declaration"], File.read!(ref["declaration"]))
    write(@reference, JSON.encode!(wrong))
    assert [%{"status" => "unverified"}] = tune(event, report(wrong))["objectives"]
    write(@reference, JSON.encode!(ref))
    compare_detection(context)
  end

  defp compare_detection(%{ref: ref, event: event}) do
    original = tune(event, report(ref))

    assert [%{"status" => "pass", "evidence" => %{"cases" => [%{"status" => "detected"}]}}] =
             original["objectives"]

    write("base.json", JSON.encode!(original))

    write(ref["proof"], "# removed assertion")

    survivor = %{
      report(ref)
      | "result" => "survived",
        "variant" => @pass,
        "reason" => "proof passed"
    }

    result = tune(event, survivor, against: "base.json")
    assert result["comparison"]["verifiers_changed"]
    assert result["comparison"]["status"] == "comparable"

    assert [
             %{
               "current" => 0,
               "baseline" => 1,
               "delta" => -1,
               "gap" => 1,
               "status" => "fail",
               "direction" => "maximize"
             }
           ] = result["objectives"]

    result
  end

  test "missing, malformed or incomplete project references cannot establish detection", %{
    ref: ref,
    event: event
  } do
    assert [%{"status" => "unverified"}] = tune(event, nil)["objectives"]

    for invalid <- [
          nil,
          "{",
          "{}",
          "[]",
          JSON.encode!(Map.delete(ref, "expected_failure")),
          JSON.encode!(%{ref | "script" => "../outside"})
        ] do
      if invalid, do: write(@reference, invalid), else: File.rm!(@reference)

      assert [%{"current" => nil, "gap" => nil, "status" => "unverified"}] =
               tune(event, report(ref))["objectives"]
    end
  end

  test "stale, calibration, incomplete and unrelated outcomes never pass", %{
    ref: ref,
    event: event
  } do
    record = report(ref)
    snapshot = record["snapshot"]
    for field <- Map.keys(record), do: unverified(Map.delete(record, field), event, snapshot)

    for {key, value} <- [
          snapshot: "stale",
          obligation: "another",
          defect: "another",
          proof: "another",
          test_id: "wrong",
          calibration: true,
          baseline: "fail",
          applications: 2,
          defect_confirmed: false,
          expected_failure: "other",
          transformation: %{},
          reason: " ",
          fixture_digest: "stale",
          challenge_digest: "stale",
          obligation_revision: "stale",
          result: "unverified",
          result: "survived",
          variant: @pass,
          variant: %{@failed | "failure" => "exception"},
          variant: %{@failed | "assertion" => "unrelated"}
        ] do
      unverified(Map.put(record, to_string(key), value), event, snapshot)
    end
  end

  test "a matching report cannot supply its own obligation or proof", %{ref: ref, event: event} do
    copy = "test/fixtures/copy.obligations.md"
    write(copy, File.read!(ref["declaration"]))

    for {key, value} <- [
          {"obligation", "missing.I0"},
          {"test_id", "other"},
          {"declaration", copy}
        ] do
      changed = Map.put(ref, key, value)
      write(@reference, JSON.encode!(changed))
      unverified(report(changed), event)
    end

    write(@reference, JSON.encode!(ref))

    for status <- ~w(fail skip excluded),
        do: unverified(report(ref), %{event | "status" => status})

    unverified(report(ref), %{event | "file" => "test/contracts/other_test.exs"})
    write(ref["declaration"], "### demo.lookup.I1\n")
    unverified(report(ref), event)
  end

  test "source edit must still apply exactly once", %{ref: ref, event: event} do
    for source <- ["lookup(:alias)", "lookup(:exact, :exact)"] do
      write(@edit["file"], source)
      unverified(report(ref), event)
    end
  end

  defp unverified(record, event, snapshot \\ Evidence.snapshot()) do
    scope = Obligations.resolve([])
    proofs = Obligations.proofs(scope, [event])

    observation =
      DefectChallenge.measure(record, snapshot, DefectChallenge.reference(), scope, proofs)

    assert observation.status == :unavailable
    assert observation.metrics == %{}
  end

  defp tune(event, record, opts \\ []) do
    command = fn "mix", ["test" | _], _ ->
      {"PLUMBLINE_TEST " <> JSON.encode!(event) <> "\nPLUMBLINE_SUITE 1\n", 0}
    end

    path = if record, do: write("challenge.json", JSON.encode!(record))
    Tune.run([only: "defect_detection", challenge: path, command: command] ++ opts)
  end

  defp report(ref) do
    ref
    |> Map.drop(~w(script declaration fixture))
    |> Map.merge(%{
      "snapshot" => Evidence.snapshot(),
      "calibration" => false,
      "baseline" => "pass",
      "applications" => 1,
      "defect_confirmed" => true,
      "result" => "detected",
      "variant" => @failed,
      "reason" => "alias accepted",
      "challenge_digest" => digest(ref["script"]),
      "obligation_revision" => digest(ref["declaration"]),
      "fixture_digest" => digest(ref["fixture"])
    })
  end

  defp write(file, content) do
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, content)
    file
  end

  defp digest(file), do: Base.encode16(:crypto.hash(:sha256, File.read!(file)))
end
