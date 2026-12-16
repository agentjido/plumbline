# Run from a disposable LLMDB checkout with Covenant proofs, a local Plumbline
# dependency and a fresh MIX_ENV=test build of this exact checkout.
#
#   MIX_ENV=test mix run --no-compile --no-start /path/to/plumbline/experiments/llmdb_lookup.exs > /tmp/lookup.json
#
# Append --weaken to remove the exact lookup assertion in memory for calibration.
# Use the unmodified command for a real trial. Never score this public fixture
# as a hidden acceptance case. See PLUMBLINE_PLAN.md, section 1.

defmodule LookupChallenge do
  use GenServer

  @obligation "llmdb.lookup.I1"
  @contract "test/contracts/llmdb/lookup.obligations.md"
  @fixture "test/support/llm_db/contract_fixture.ex"
  @proof "test/contracts/proofs/lookup_contract_test.exs"
  @source "lib/llm_db/packaged_lookup.ex"
  @line "case lookup_model(db, provider, id, :canonical) do"
  @mutant String.replace(@line, ":canonical", ":alias")
  @assertion ~S|assert {:error, :not_found} = LLMDB.model(:openai, "short", match: :exact)|

  def run(args) do
    snapshot = Plumbline.Evidence.snapshot()
    revision = digest(@contract)
    fixture = digest(@fixture)
    challenge = digest(__ENV__.file)

    {result, reason} =
      with true <- args in [[], ["--weaken"]] and Mix.env() == :test,
           false <- is_nil(revision) or is_nil(fixture),
           "pass" <- trial("original", args),
           mutant <- trial("mutant", args),
           ^challenge <- digest(__ENV__.file),
           ^snapshot <- Plumbline.Evidence.snapshot() do
        case mutant do
          "expected_failure" -> {"detected", "exact_lookup_returned_alias_target"}
          "pass" -> {"survived", "proof_passed_with_confirmed_defect"}
          _ -> {"unverified", "invalid_mutant_run"}
        end
      else
        false -> {"unverified", "invalid_environment_or_arguments"}
        true -> {"unverified", "missing_contract_or_fixture"}
        "invalid" -> {"unverified", "invalid_baseline_run"}
        _ -> {"unverified", "inputs_changed"}
      end

    JSON.encode!(%{
      defect: "lookup.exact_follows_alias",
      obligation: @obligation,
      obligation_revision: revision,
      fixture_digest: fixture,
      proof: @proof,
      snapshot: snapshot,
      challenge_digest: challenge,
      transformation: %{file: @source, from: @line, to: @mutant},
      expected_failure: @assertion,
      calibration: args == ["--weaken"],
      result: result,
      reason: reason
    })
    |> IO.puts()
  end

  defp digest(path) do
    if File.regular?(path), do: Base.encode16(:crypto.hash(:sha256, File.read!(path)))
  end

  defp trial(mode, args) do
    ebin = Path.join(Mix.Project.build_path(), "lib/*/ebin")
    command = ["-pa", ebin, __ENV__.file, "--worker", mode | args]

    case System.cmd("elixir", command, stderr_to_stdout: true) do
      {out, 0} when out in ["pass\n", "expected_failure\n"] -> String.trim(out)
      _ -> "invalid"
    end
  end

  # Each worker loads only one implementation and one proof in a fresh VM.
  def worker(mode, args) do
    spawn(fn ->
      Process.sleep(30_000)
      System.halt(1)
    end)

    Mix.start()
    Application.put_env(:covenant, :contracts_dir, "test/contracts")
    Application.put_env(:covenant, :test_paths, ["test/contracts/proofs"])
    Process.register(self(), __MODULE__)
    ExUnit.start(autorun: false, seed: 0, formatters: [__MODULE__])
    Code.compiler_options(ignore_module_conflict: true)

    source = File.read!(@source)
    proof = File.read!(@proof)
    source = if mode == "mutant", do: replace_once(source, @line, @mutant), else: source
    proof = if args == ["--weaken"], do: replace_once(proof, @assertion, ""), else: proof
    Code.compile_string(source, @source)
    Code.compile_string(proof, @proof)

    # Independent positive control. An ineffective edit cannot earn a survivor.
    defmodule Control do
      use ExUnit.Case
      @mode mode

      test "the fixture exhibits the expected lookup behavior" do
        LLMDB.Test.ContractFixture.install()
        result = LLMDB.model(:openai, "short", match: :exact)

        case @mode do
          "original" -> assert result == {:error, :not_found}
          "mutant" -> assert {:ok, %{provider: :openai, id: "vendor/model:stable"}} = result
        end
      end
    end

    %{total: 2, failures: failures, skipped: 0, excluded: 0} = ExUnit.run()

    receive do
      {:proof, nil} when failures == 0 ->
        IO.puts("pass")

      {:proof, {:failed, [{:error, %ExUnit.AssertionError{} = error, _}]}}
      when failures == 1 and mode == "mutant" ->
        {:error, :not_found} = error.left

        {:ok, %{__struct__: LLMDB.Model, provider: :openai, id: "vendor/model:stable"}} =
          error.right

        true = Macro.to_string(error.expr) == Macro.to_string(Code.string_to_quoted!(@assertion))
        IO.puts("expected_failure")
    after
      0 -> System.halt(1)
    end
  end

  defp replace_once(input, search, replacement) do
    [before, after_text] = String.split(input, search)
    before <> replacement <> after_text
  end

  # Only the executed Covenant test can supply the witness.
  def init(_), do: {:ok, nil}

  def handle_cast(
        {:test_finished,
         %{tags: %{obligation: @obligation, covenant_component: "llmdb.lookup"}, state: state}},
        _
      ) do
    send(__MODULE__, {:proof, state})
    {:noreply, nil}
  end

  def handle_cast(_, _), do: {:noreply, nil}
end

case System.argv() do
  ["--worker", mode | args] -> LookupChallenge.worker(mode, args)
  args -> LookupChallenge.run(args)
end
