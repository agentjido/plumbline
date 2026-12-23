defmodule Mix.Tasks.Plumbline.CiTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Ci
  alias Plumbline.Contract.Spec
  alias Plumbline.Evidence
  alias Plumbline.Plan

  @moduletag :tmp_dir
  @lock "test/plumbline/standard.lock"

  test "the shell gets 0 or 1 from CI, and the report never reruns checks", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule HookProbe.MixProject do
      use Mix.Project

      def project, do: [app: :hook_probe, version: "0.1.0", aliases: [compile: &probe/1]]

      defp probe(_args) do
        IO.puts("Running compile probe")
        if File.exists?("fail"), do: Mix.raise("probe diagnostic", exit_status: 7)
      end
    end
    """)

    File.write!(Path.join(dir, ".plumbline.exs"), """
    [xref: false, credo: false, plumbline_credo: false, doctor: false, dialyzer: false, coverage: false]
    """)

    File.write!(Path.join(dir, ".formatter.exs"), ~s([inputs: ["sample.exs"]]))
    File.write!(Path.join(dir, "sample.exs"), "x = 1\n")
    assert {success, 0} = mix(dir, "plumbline.ci")
    assert success =~ "Plumbline passed all checks."
    refute success =~ "plumbline.climb"

    File.write!(Path.join(dir, "sample.exs"), "x=1\n")
    File.touch!(Path.join(dir, "fail"))
    assert {failure, 1} = mix(dir, "plumbline.ci")
    assert failure =~ "sample.exs"
    assert failure =~ "probe diagnostic"
    assert failure =~ "compile failed (check exit 7)"
    assert failure =~ "Plumbline failed checks: compile, format"

    assert {fresh, 0} = mix(dir, "plumbline")
    assert fresh =~ ~r/✗ Build +compile, format/
    assert fresh =~ "FAIL  0/2 checks"
    assert fresh =~ "probe diagnostic"
    assert fresh =~ "sample.exs"
    refute fresh =~ "Running compile probe"
    assert {verbose, 0} = mix(dir, ["plumbline", "--verbose"])
    assert verbose =~ "Running compile probe"
    assert verbose =~ ~r/Failed +compile, format/
    assert {json, 0} = mix(dir, ["plumbline", "--agent"])
    assert %{"failures" => ["compile", "format"]} = JSON.decode!(json)

    evidence = Path.join(dir, "cover/plumbline-run.json")
    recorded = File.read!(evidence)
    assert {report, 0} = mix(dir, ["plumbline", "--report"])
    assert report =~ ~r/Failed +compile, format/
    refute report =~ "Running compile probe"
    assert File.read!(evidence) == recorded
  end

  test "a bare project fails the Readable check only above the local file limit", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule LengthProbe.MixProject do
      use Mix.Project
      def project, do: [app: :length_probe, version: "0.1.0"]
    end
    """)

    File.mkdir_p!(Path.join(dir, "lib"))
    path = Path.join(dir, "lib/length_probe.ex")
    config = Path.join(dir, ".plumbline.exs")
    File.write!(config, "[coverage: false, doctor: false, dialyzer: false]")
    File.write!(path, String.duplicate("# example\n", 1_501))
    assert {failure, 1} = mix(dir, "plumbline.ci")
    assert failure =~ "lib/length_probe.ex:1501"
    assert failure =~ "1501 lines (limit 1500, 1 over)"
    assert failure =~ "failed checks: plumbline_credo"

    File.write!(path, String.duplicate("# example\n", 1_500))
    assert {output, 0} = mix(dir, "plumbline.ci")
    assert output =~ "Plumbline passed all checks."
  end

  # Load this checkout's compiled tasks in a clean Mix project without fetching packages.
  defp mix(dir, task) do
    libs = Path.dirname(Application.app_dir(:plumbline))

    System.cmd("mix", List.wrap(task),
      cd: dir,
      env: [{"ERL_LIBS", libs}, {"PLUMBLINE_BASE_LOCK", nil}],
      stderr_to_stdout: true
    )
  end

  test "CI enforces the compiled API at Build without running the coverage suite", %{tmp_dir: dir} do
    {source, body} = api_project(dir)
    assert {_, 0} = mix(dir, "plumbline.ci")
    assert {proposal, 0} = mix(dir, "plumbline.lock")
    assert proposal =~ "through build"
    refute File.exists?(Path.join(dir, @lock))
    assert {_, 0} = mix(dir, ["plumbline.lock", "--write"])
    assert File.read!(Path.join(dir, @lock)) =~ "through build\napi "
    File.write!(source, String.replace(body, "integer()", "number()"))

    assert {failure, 1} = mix(dir, "plumbline.ci")
    assert failure =~ "Public API changed for PublicProbe"
    assert failure =~ "failed checks: api"
    assert {report, 0} = mix(dir, ["plumbline", "--report"])
    assert report =~ "Measured   Build"
    assert report =~ "Protected  Build + API"
    assert report =~ "API tests  1 · protected · failed"
    assert {_, 1} = mix(dir, ["plumbline.lock", "--write"])

    File.write!(source, body)
    path = Path.join(dir, "test/plumbline/public_probe_test.exs")
    test_source = File.read!(path)

    File.write!(
      path,
      String.replace(
        test_source,
        "public_api PublicProbe",
        "@tag :skip\n  public_api PublicProbe"
      )
    )

    assert {skipped, 1} = mix(dir, "plumbline.ci")
    assert skipped =~ "Run every public_api test"
    assert skipped =~ "failed checks: api, api.lock"
  end

  test "two contracts in one file cannot satisfy a different file", %{tmp_dir: dir} do
    api_project(dir)
    path = Path.join(dir, "test/plumbline/public_probe_test.exs")
    second = String.replace(File.read!(path), "PublicProbeTest", "SecondProbeTest")
    File.write!(path, second, [:append])
    missing = "test/plumbline/empty_test.exs"
    File.write!(Path.join(dir, missing), "defmodule EmptyTest do\n  use Plumbline.APICase\nend")

    for task <- ["plumbline.ci", ["plumbline", "--only", "api"]] do
      assert {failure, 1} = mix(dir, task)
      assert failure =~ "missing passing test #{missing}"
    end

    assert {_, 1} = mix(dir, ["plumbline.lock", "--write"])
  end

  test "a malformed API contract blocks CI and proposals even with coverage off", %{tmp_dir: dir} do
    api_project(dir)
    path = "test/plumbline/invalid_test.exs"
    File.write!(Path.join(dir, path), "defmodule InvalidTest do\n  use Plumbline.APICase\n")

    assert {failure, 1} = mix(dir, "plumbline.ci")
    assert failure =~ "#{path}:1 invalid API contract"
    assert failure =~ "failed checks: api"
    assert {_, 1} = mix(dir, ["plumbline.lock", "--write"])
    assert {json, 1} = mix(dir, ["plumbline", "--only", "api", "--agent"])
    assert json =~ "#{path}:1 invalid API contract"
  end

  test "API requirements use the compiled module behind an alias", %{tmp_dir: dir} do
    api_project(dir)
    path = Path.join(dir, "test/plumbline/public_probe_test.exs")
    config = Path.join(dir, ".plumbline.exs")
    original = File.read!(config)

    File.write!(
      path,
      String.replace(
        File.read!(path),
        "public_api PublicProbe",
        "alias PublicProbe, as: Demo\n  public_api Demo"
      )
    )

    File.write!(config, "[api: [enabled: true, required: [\"Demo\"]]] ++ " <> original)

    for task <- ["plumbline.ci", ["plumbline", "--only", "api"]] do
      assert {failure, 1} = mix(dir, task)
      assert failure =~ "missing passing test Demo"
    end

    File.write!(config, "[api: [enabled: true, required: [\"PublicProbe\"]]] ++ " <> original)
    assert {_, 0} = mix(dir, "plumbline.ci")
    assert {_, 0} = mix(dir, ["plumbline", "--only", "api"])
  end

  test "ExUnit setup cannot substitute a different module for a contract", %{tmp_dir: dir} do
    {source, body} = api_project(dir)

    File.write!(
      Path.join(dir, "lib/other_probe.ex"),
      String.replace(body, "PublicProbe", "OtherProbe")
    )

    File.write!(source, String.replace(body, "integer()", "number()"))

    path = Path.join(dir, "test/plumbline/public_probe_test.exs")
    setup = "setup do\n    %{plumbline_api_module: OtherProbe}\n  end"
    File.write!(path, String.replace(File.read!(path), "public_api ", setup <> "\n  public_api "))

    assert {output, 1} = mix(dir, "plumbline.ci")
    assert output =~ "Public API changed for PublicProbe"
  end

  test "the climb identifies a failing Gherkin scenario with coverage off", %{tmp_dir: dir} do
    build_project(dir)
    behavior = Path.join(dir, "test/plumbline/behavior")
    File.mkdir_p!(behavior)

    File.cp!(
      "test/fixtures/bdd/subscription.feature",
      Path.join(behavior, "subscription.feature")
    )

    source = Path.join(dir, "lib/subscription.ex")

    implementation = """
    defmodule Subscription do
      def receive_signal(:expired, :authenticated), do: :stored
      def claim(:expired, :available), do: {:denied, :available}
      def complete(:expired, :claimed), do: :completed
    end
    """

    File.write!(
      source,
      String.replace(implementation, "{:denied, :available}", "{:ok, :claimed}")
    )

    File.write!(Path.join(behavior, "subscription_test.exs"), """
    defmodule SubscriptionTest do
      use ExUnit.Case
      @moduletag obligation: "BR-001"

      @tag scenario: "accept-incoming-signals"
      test "store a signal" do
        assert :stored = Subscription.receive_signal(:expired, :authenticated)
      end

      @tag scenario: "prevent-new-claims"
      test "deny a new claim" do
        File.touch!("claim-ran")
        assert {:denied, :available} = Subscription.claim(:expired, :available)
      end

      @tag scenario: "complete-existing-work"
      test "finish work" do
        assert :completed = Subscription.complete(:expired, :claimed)
      end
    end
    """)

    assert {failure, 1} = mix(dir, "plumbline.ci")
    assert failure =~ "BR-001 · 2/3 scenarios passed"
    assert {climb, 0} = mix(dir, ["plumbline.climb", "--limit", "1"])

    assert climb =~
             "BR-001/prevent-new-claims (assertion) at test/plumbline/behavior/subscription_test.exs:"

    evidence = Path.join(dir, "cover/plumbline-run.json")
    recorded = File.read!(evidence)
    File.rm!(Path.join(dir, "claim-ran"))
    assert {one, 0} = mix(dir, ~w(plumbline.behavior --scenario accept-incoming-signals --agent))
    assert %{"scenarios" => [%{"status" => "pass"}], "passed" => 1} = JSON.decode!(one)
    refute File.exists?(Path.join(dir, "claim-ran"))
    assert {all, 1} = mix(dir, ~w(plumbline.behavior --feature subscription))
    assert all =~ "fail  BR-001/prevent-new-claims"
    assert {report, 0} = mix(dir, ~w(plumbline --report))
    assert report =~ "Scenarios  2/3 passed"
    assert File.read!(evidence) == recorded

    File.write!(
      Path.join(dir, "test/test_helper.exs"),
      ~s(ExUnit.start(exclude: [scenario: "accept-incoming-signals"]\))
    )

    assert {skipped, 1} = mix(dir, ~w(plumbline.behavior --scenario accept-incoming-signals))
    assert skipped =~ "excluded  BR-001/accept-incoming-signals"
    assert {_, 1} = mix(dir, "plumbline.ci")

    assert %{
             "ci" => "fail",
             "repairs" => [
               %{
                 "action" => "verify_evidence",
                 "scenario" => %{"id" => "BR-001/accept-incoming-signals", "status" => "excluded"}
               }
             ]
           } = agent_climb(dir)

    File.write!(Path.join(dir, "test/test_helper.exs"), "ExUnit.start()")
    File.write!(source, implementation)
    assert {success, 0} = mix(dir, "plumbline.ci")
    assert success =~ "BR-001 · 3/3 scenarios passed"
    assert {preview, 0} = mix(dir, "plumbline.lock")
    assert preview =~ "obligation BR-001"
    refute File.exists?(Path.join(dir, @lock))
  end

  test "an agent can follow a new feature from missing proof to failed assertion to pass", %{
    tmp_dir: dir
  } do
    build_project(dir)
    behavior = Path.join(dir, "test/plumbline/behavior")
    File.mkdir_p!(behavior)
    file = "test/plumbline/behavior/retry.feature"
    id = "delivery.I1/replay"

    feature = """
    @obligation:delivery.I1
    Feature: Deliver each payment event once
      @scenario:replay
      Scenario: Ignore a webhook retry
        Given the first delivery succeeded
        When the same event arrives again
        Then the account receives one credit
    """

    File.write!(Path.join(dir, file), feature)
    source = Path.join(dir, "lib/credits.ex")

    implementation = """
    defmodule Credits do
      def count(ids), do: length(ids)
    end
    """

    File.write!(source, implementation)

    File.write!(Path.join(dir, "test/credits_test.exs"), """
    defmodule CreditsTest do
      use ExUnit.Case
      test "different events count separately", do: assert(Credits.count([1, 2]) == 2)
    end
    """)

    assert {_, 0} = mix(dir, "test")
    assert {_, 1} = mix(dir, "plumbline.ci")

    assert %{
             "ci" => "fail",
             "specification" => digest,
             "repairs" => [%{"action" => "add_proof", "scenario" => missing}]
           } =
             agent_climb(dir)

    assert missing["id"] == id
    assert missing["status"] == "missing"
    assert missing["feature_file"] == file
    assert missing["steps"] =~ "Then the account receives one credit"

    File.write!(Path.join(behavior, "credits_test.exs"), """
    defmodule DeliveryTest do
      use ExUnit.Case
      @tag obligation: "#{missing["obligation"]}", scenario: "#{missing["scenario"]}"
      test "a retry credits once", do: assert(Credits.count([1, 1]) == 1)
    end
    """)

    assert %{"state" => "stale", "repairs" => [%{"action" => "measure"}]} = agent_climb(dir)
    assert {_, 1} = mix(dir, "plumbline.ci")

    assert %{
             "repairs" => [
               %{
                 "action" => "inspect_failure",
                 "run" => ["mix" | args],
                 "scenario" => %{"status" => "fail", "id" => ^id, "line" => 4}
               }
             ]
           } =
             agent_climb(dir)

    assert args == ["plumbline.behavior", "--scenario", id, "--agent"]
    assert {failed, 1} = mix(dir, args)
    assert failed =~ "assertion"

    File.write!(source, String.replace(implementation, "length(ids)", "length(Enum.uniq(ids))"))
    assert {_, 0} = mix(dir, args)
    assert %{"state" => "stale", "ci" => "unverified"} = agent_climb(dir)
    assert {_, 0} = mix(dir, "plumbline.ci")

    assert %{
             "ci" => "pass",
             "specification" => ^digest,
             "failures" => [],
             "scenarios" => %{"pass" => 1}
           } = agent_climb(dir)

    assert File.read!(Path.join(dir, file)) == feature
    refute File.exists?(Path.join(dir, @lock))
  end

  @tag timeout: 120_000
  test "a passing scenario can climb by detecting more of the same changes", %{tmp_dir: dir} do
    build_project(dir)
    behavior = Path.join(dir, "test/plumbline/behavior")
    File.mkdir_p!(behavior)
    code = Path.join(dir, "lib/maintainer.ex")
    rule = Path.join(behavior, "retry.feature")
    proof = Path.join(behavior, "retry_test.exs")

    File.write!(code, """
    defmodule Maintainer do
      def retry(at_queue, current) do
        attempts = if at_queue == :allowed and current == :allowed, do: [:write], else: []
        applied = if current == :allowed, do: attempts, else: []
        %{attempts: attempts, applied: applied}
      end
    end
    """)

    File.write!(rule, """
    @obligation:hozen.retry.I1
    Feature: Check current access before a retry
      @scenario:revoked
      Scenario: Permission changes while a write is pending
        Given an authorized edit is queued
        When the owner revokes access before the retry
        Then the maintainer makes no write attempt
        And the repository stays unchanged
    """)

    weak = """
    defmodule RetryTest do
      use ExUnit.Case
      @tag obligation: "hozen.retry.I1", scenario: "revoked"
      test "stop when access is revoked" do
        result = Maintainer.retry(:allowed, :revoked)
        assert result.applied == []
      end
    end
    """

    fixed = Enum.map([code, rule], &File.read!/1)
    File.write!(proof, weak)

    File.write!(Path.join(dir, "test/allowed_test.exs"), """
    defmodule AllowedTest do
      use ExUnit.Case
      test "an authorized edit succeeds" do
        assert Maintainer.retry(:allowed, :allowed).applied == [:write]
      end
    end
    """)

    assert {_, 0} = mix(dir, "plumbline.ci")

    assert %{
             "ci" => "pass",
             "specification" => spec,
             "proof_strength" => [%{"status" => "unmeasured", "obligation" => id}]
           } = agent_climb(dir)

    challenge = [
      "plumbline.challenge",
      id,
      "--module",
      "Maintainer",
      "--control",
      "test/allowed_test.exs"
    ]

    assert {_, 1} = mix(dir, challenge)

    assert %{
             "ci" => "pass",
             "scenarios" => %{"pass" => 1},
             "proof_strength" => [
               %{
                 "scope" => "module",
                 "challenge_set" => set,
                 "killed" => 2,
                 "survived" => 8,
                 "triage" => %{
                   "reach" => %{"called" => 8},
                   "coverage" => %{"detected" => other, "missed" => missed}
                 },
                 "cases" => [%{"id" => "hozen.retry.I1/revoked", "killed" => 2}]
               }
             ],
             "repairs" => [
               %{
                 "action" => "strengthen_proof",
                 "advisory" => true,
                 "run" => ["mix" | ^challenge],
                 "survivor" => %{"at" => "lib/maintainer.ex:" <> _},
                 "scenario" => scenario
               }
             ]
           } = agent_climb(dir)

    assert {other, missed} == {6, 2}
    assert scenario["steps"] =~ "no write attempt"
    assert scenario["file"] == "test/plumbline/behavior/retry_test.exs"
    assert {text, 0} = mix(dir, ~w(plumbline.climb --limit 1))
    assert text =~ "hozen.retry.I1/revoked"
    assert text =~ "2 killed, 8 survived"

    strong = """
        assert result.attempts == []
        assert result.applied == []
    """

    File.write!(proof, String.replace(weak, "    assert result.applied == []\n", strong))
    assert %{"state" => "stale", "proof_strength" => []} = agent_climb(dir)
    assert {_, 0} = mix(dir, "plumbline.ci")
    assert %{"proof_strength" => [%{"status" => "unverified"}]} = agent_climb(dir)
    assert {_, 1} = mix(dir, challenge)

    assert %{
             "ci" => "pass",
             "specification" => ^spec,
             "proof_strength" => [
               %{
                 "challenge_set" => ^set,
                 "killed" => 6,
                 "survived" => 4,
                 "triage" => %{"action" => "stop_for_review", "coverage" => %{"detected" => 4}},
                 "cases" => [%{"killed" => 6}]
               }
             ],
             "repairs" => repairs
           } = agent_climb(dir)

    refute Enum.any?(repairs, &(&1["action"] == "strengthen_proof"))
    assert Enum.map([code, rule], &File.read!/1) == fixed
    refute File.exists?(Path.join(dir, @lock))
  end

  defp agent_climb(dir) do
    assert {json, 0} = mix(dir, ~w(plumbline.climb --agent --limit 1))
    JSON.decode!(json)
  end

  defp build_project(dir) do
    File.mkdir_p!(Path.join(dir, "lib"))
    File.mkdir_p!(Path.join(dir, "test/plumbline"))

    File.write!(Path.join(dir, "mix.exs"), """
    defmodule PublicProbe.MixProject do
      use Mix.Project
      def project, do: [app: :public_probe, version: "0.1.0", prune_code_paths: false]
    end
    """)

    File.write!(Path.join(dir, ".plumbline.exs"), """
    [credo: false, plumbline_credo: false, doctor: false, dialyzer: false, coverage: false]
    """)

    File.write!(Path.join(dir, ".formatter.exs"), ~s([inputs: ["lib/*.ex"]]))
    File.write!(Path.join(dir, "test/test_helper.exs"), "ExUnit.start()")
  end

  defp api_project(dir) do
    build_project(dir)
    source = Path.join(dir, "lib/public_probe.ex")

    body = """
    defmodule PublicProbe do
      @spec read() :: integer()
      def read, do: 1
    end
    """

    File.write!(source, body)

    File.write!(Path.join(dir, "test/plumbline/public_probe_test.exs"), """
    defmodule PublicProbeTest do
      use Plumbline.APICase
      public_api PublicProbe do
        @spec read() :: integer()
      end
      test "outside the API check", do: flunk("unrelated test")
    end
    """)

    {source, body}
  end

  test "CI runs coverage in test and forwards the selected Credo checks", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/plumbline/api")
      File.write!("test/plumbline/api/demo_test.exs", "use Plumbline.APICase")
      plan = Plan.current()

      output =
        capture_io(fn ->
          assert :ok ==
                   Ci.run_plan(plan, fn "mix", args, opts ->
                     send(self(), {args, opts[:env]})
                     {"| 90.00% | Total |\n", 0}
                   end)
        end)

      assert output =~ "Plumbline passed all checks."
      assert_received {["plumbline.coverage" | _], [{"MIX_ENV", "test"}]}
      assert_received {["plumbline.api.check" | _], [{"MIX_ENV", "test"}]}

      assert_received {["credo", "--strict", "--config-file", _, "--format", "json"],
                       [{"MIX_ENV", _}, {"PLUMBLINE_CREDO_RULES", rules}]}

      assert length(String.split(rules, "\n")) == 29
      assert rules =~ "Plumbline.Credo.MaxFileLength"
      assert {:measured, results} = Evidence.read(plan)
      assert Enum.find(results, &(&1.id == "coverage")).metrics["line_percent"] == 90.0
      refute File.exists?("cover/plumbline.txt")
    end)
  end

  test "a failed threshold fails CI and retains the new measurement", %{tmp_dir: dir} do
    coverage = List.keyfind(Plan.current(), :coverage, 0)
    checks = [coverage, {:other, "after", Spec.command({["later"], "other"})}]

    File.cd!(dir, fn ->
      capture_io(fn ->
        assert_raise Mix.Error, ~r/failed checks: coverage/, fn ->
          Ci.run_plan(checks, fn
            "mix", ["plumbline.coverage", "90"], _ ->
              {"| 89.99% | Total |\n", 3}

            "mix", ["later"], _ ->
              send(self(), :ran_later)
              {"", 0}
          end)
        end
      end)

      assert_received :ran_later
      assert {:measured, results} = Evidence.read(checks)
      assert Enum.find(results, &(&1.id == "coverage")).metrics["line_percent"] == 89.99
    end)
  end

  test "a protected Build passes with API evidence and advisory findings until Readable is approved",
       %{
         tmp_dir: dir
       } do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.mkdir_p!("test/plumbline")
      File.write!("test/plumbline/demo_test.exs", "use Plumbline.APICase")
      digest = Plumbline.Runner.report().api.digest
      plan = Plan.current()

      check = fn "mix", args, _ ->
        case args do
          ["credo", "--strict", "--format", "json"] ->
            {"", 16}

          ["plumbline.coverage" | _] ->
            {"| 50.00% | Total |", 3}

          ["plumbline.api.check" | _] ->
            send(self(), :checked_api)
            {"", 0}

          _ ->
            {"", 0}
        end
      end

      File.write!(@lock, "plumbline 1\nthrough build\napi #{digest}\n")
      output = capture_io(fn -> assert :ok = Ci.run_plan(plan, check) end)
      assert_received :checked_api
      assert output =~ "Advisory above Build · credo, coverage"
      assert output =~ "passed protected Build + API"
      refute output =~ "passed all checks"
      assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Readable"

      File.write!(@lock, "plumbline 1\nthrough readable\napi #{digest}\n")

      output =
        capture_io(fn ->
          error = assert_raise Mix.Error, fn -> Ci.run_plan(plan, check) end
          assert error.mix == 1
          assert error.message =~ "failed checks: credo, standard.lock"
          refute error.message =~ "coverage"
        end)

      assert_received :checked_api
      assert output =~ "Advisory above Readable · coverage"
    end)
  end

  test "the CI entry point rejects a project with all checks disabled", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", """
      [compile: false, xref: false, credo: false, plumbline_credo: false, doctor: false, dialyzer: false, coverage: false]
      """)

      assert_raise Mix.Error, ~r/No Plumbline checks/, fn -> Ci.run([]) end
    end)
  end

  test "unexpected flags fail CI" do
    assert_raise Mix.Error, ~r/Usage/, fn -> Ci.run(["--skip"]) end
  end

  test "the Plumbline step loads a compiled project rule before running any checks", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule MarkerProbe.MixProject do
      use Mix.Project
      def project, do: [app: :marker_probe, version: "0.1.0", prune_code_paths: false]
    end
    """)

    File.mkdir_p!(Path.join(dir, "lib"))

    File.write!(Path.join(dir, "lib/marker.ex"), """
    defmodule MarkerProbe.Marker do
      use Credo.Check, category: :refactor, explanations: [check: "Detect markers."]
      @impl true
      def run(%SourceFile{} = file, params) do
        if String.starts_with?(SourceFile.source(file), "# marker") do
          [format_issue(IssueMeta.for(file, params), line_no: 1, message: "Remove project marker.")]
        else
          []
        end
      end
    end
    """)

    File.write!(Path.join(dir, "lib/trigger.ex"), "# marker")

    File.write!(Path.join(dir, ".plumbline.exs"), """
    [credo: false, plumbline_credo: [rules: [MarkerProbe.Marker]],
     compile: false, xref: false, coverage: false, doctor: false, dialyzer: false]
    """)

    assert {missing, 1} = mix(dir, ["plumbline", "--report"])
    assert missing =~ "Missing Credo check MarkerProbe.Marker"
    assert {_, 0} = mix(dir, "compile")
    assert {failure, 1} = mix(dir, "plumbline.ci")
    assert failure =~ "Remove project marker."
    assert failure =~ "failed checks: plumbline_credo"
  end

  test "a compiled project plugin is available to the CLI without running the project", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule LocalCheckProbe.MixProject do
      use Mix.Project
      def project, do: [app: :local_check_probe, version: "0.1.0", prune_code_paths: false]
    end
    """)

    File.mkdir_p!(Path.join(dir, "lib"))

    File.write!(Path.join(dir, "lib/local_check_probe.ex"), """
    defmodule LocalCheckProbe do
      @behaviour Plumbline.Plugin
      @impl true
      def plan(_, _), do: {:ok, %Plumbline.Contract.Spec{args: ["compile", "--warnings-as-errors"], description: "Local check"}}
    end
    """)

    File.write!(Path.join(dir, ".plumbline.exs"), "[plugins: [LocalCheckProbe]]")

    assert {missing, 1} = mix(dir, ["plumbline", "--report"])
    assert missing =~ "LocalCheckProbe"
    refute missing =~ "Compiling 1 file"
    assert {_, 0} = mix(dir, "compile")
    assert {output, 0} = mix(dir, ["plumbline", "--report"])
    assert output =~ ~r/on +LocalCheckProbe +Local check/
    refute output =~ "Compiling 1 file"
    refute File.exists?(Path.join(dir, "cover/plumbline-run.json"))
  end

  test "a separate proof can fail a protected scenario", %{tmp_dir: dir} do
    build_project(dir)
    behavior = Path.join(dir, "test/plumbline/behavior")
    File.mkdir_p!(behavior)
    source = Path.join(dir, "lib/pricing.ex")
    File.write!(source, "defmodule Pricing do\n  def batch, do: {2, :call}\nend\n")

    File.write!(Path.join(behavior, "pricing.feature"), """
    @obligation:pricing.I1
    Feature: Quote batch prices
      @scenario:batch
      Scenario: Apply the discount
        Given a token costs 4
        When the caller requests a batch price
        Then the price is 2 per token
    """)

    File.write!(Path.join(behavior, "price_test.exs"), """
    defmodule PriceTest do
      use ExUnit.Case
      @tag obligation: "pricing.I1", scenario: "batch"
      test "amount", do: assert({2, _} = Pricing.batch())
    end
    """)

    assert {_, 0} = mix(dir, "plumbline.ci")
    assert {_, 0} = mix(dir, ~w(plumbline.lock --write))
    approved = File.read!(Path.join(dir, @lock))
    assert approved =~ "\nbehavior "

    extra = "test/contracts/strength/unit_test.exs"
    File.mkdir_p!(Path.join(dir, Path.dirname(extra)))

    File.write!(Path.join(dir, extra), """
    defmodule UnitTest do
      use ExUnit.Case
      @tag obligation: "pricing.I1", scenario: "batch"
      test "unit", do: assert({_, :token} = Pricing.batch())
    end
    """)

    assert {_, 1} = mix(dir, "plumbline.ci")
    assert %{"ci" => "fail", "repairs" => [repair]} = agent_climb(dir)
    assert %{"action" => "inspect_failure", "run" => ["mix" | args]} = repair
    assert repair["message"] =~ "#{extra}:4"
    assert args == ~w(plumbline.behavior --scenario pricing.I1/batch --agent)
    assert {failed, 1} = mix(dir, args)
    assert failed =~ extra

    File.write!(source, String.replace(File.read!(source), ":call", ":token"))
    assert {_, 0} = mix(dir, "plumbline.ci")
    assert {json, 0} = mix(dir, args)
    assert %{"passed" => 1, "scenarios" => [scenario]} = JSON.decode!(json)
    assert scenario["test_id"] == "PriceTest.test amount"

    assert [proof] = scenario["additional"]
    assert proof["test_id"] == "UnitTest.test unit"
    assert %{"file" => ^extra, "line" => 4, "status" => "pass"} = proof

    assert File.read!(Path.join(dir, @lock)) == approved
  end
end
