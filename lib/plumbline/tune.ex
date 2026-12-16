defmodule Plumbline.Tune do
  @moduledoc """
  Measure the visible standard. Only the caller selects a baseline.
  No measurement approves policy, writes a report, or changes a target.
  """

  alias Plumbline.Behavior
  alias Plumbline.Contract.Observation
  alias Plumbline.Evidence
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugins.{Credo, LookupChallenge, TestEvidence}
  alias Plumbline.Standard
  alias Plumbline.Tune.Comparison

  @policy ~w(mix.exs mix.lock .*.exs config/**/* test/test_helper.exs test/contracts/**/*.md test/plumbline/**/*)
  @fixtures ~w(test/fixtures/**/* test/support/**/*)
  @challenge_keys ~w(challenge_digest obligation_revision fixture_digest)

  @doc "Run a full or focused assessment in the current project."
  @spec run(keyword()) :: map()
  def run(opts \\ []) do
    plan = Plan.current()
    challenge = read(opts[:challenge])
    spec = elem(List.keyfind(plan, :credo, 0, {nil, nil, nil}), 2)
    snapshot = Evidence.snapshot()
    inputs = inputs(challenge)
    standard = Standard.for_project(plan, challenge != nil or opts[:only] == "defect_detection")
    behavior = Behavior.contracts(Lock.read()[:behavior])
    scope = opts[:only] || "all"
    baseline = read(opts[:against])

    context = %{
      snapshot: snapshot,
      challenge: challenge,
      spec: spec,
      obligations: standard.obligations,
      command: Keyword.get(opts, :command, &System.cmd/3)
    }

    rows = measure(standard, scope, context)

    if snapshot != Evidence.snapshot() or inputs != inputs(challenge),
      do: Mix.raise("Inputs changed during assessment. Discarded the measurements.")

    %{
      "schema_version" => 1,
      "standard" => %{
        "id" => to_string(standard.id),
        "version" => standard.version,
        "digest" =>
          Evidence.digest(
            {standard.steps, standard.obligations.requirements, spec && spec.settings}
          )
      },
      "behavior" => %{
        "count" => behavior.count,
        "status" => to_string(behavior.status),
        "digest" => behavior.digest
      },
      "snapshot" => snapshot,
      "inputs" => inputs,
      "scope" => scope,
      "complete" => nil,
      "objectives" => rows
    }
    |> Comparison.compare(baseline)
    |> summarize()
  end

  defp measure(standard, scope, context) do
    steps =
      for {step, order} <- Enum.with_index(standard.steps, 1),
          scope in ["all", to_string(step.id)],
          do: {step, order}

    if steps == [], do: Mix.raise("Unknown step #{scope}.")

    for {step, order} <- steps do
      observation = observe(step, context)
      step |> Standard.assess(observation) |> Map.put("order", order) |> inventory()
    end
  end

  defp inventory(%{"id" => id} = row) when id in ~w(tests obligation_tests) do
    cases = row["evidence"]["cases"]
    counts = Enum.frequencies_by(cases, & &1["status"])
    ids = Evidence.digest(Enum.map(cases, &{&1["id"], &1["obligation"]}))
    Map.merge(row, %{"counts" => counts, "inventory" => ids})
  end

  defp inventory(row), do: row

  # A focused test report retains every passing test for identity comparisons.
  defp summarize(%{"scope" => "all"} = report) do
    complete =
      report["behavior"]["status"] != "changed" and
        Enum.all?(report["objectives"], &passed?/1)

    %{report | "objectives" => Enum.map(report["objectives"], &compact/1), "complete" => complete}
  end

  defp summarize(report), do: report

  defp passed?(row),
    do: row["status"] == "pass" and row["preservation"]["status"] in [nil, "pass"]

  defp compact(%{"id" => "tests"} = row) do
    update_in(row, ["evidence", "cases"], &Enum.reject(&1, fn c -> c["status"] == "pass" end))
  end

  defp compact(row), do: row

  defp observe(%{id: :credo}, %{spec: nil}),
    do: %Observation{status: :unavailable, findings: ["Credo is disabled or unavailable"]}

  defp observe(%{id: :credo}, context), do: Credo.measure(context.spec, context.command)

  defp observe(%{id: :defect_detection, required: [id]}, context) do
    LookupChallenge.measure(context.challenge, context.snapshot, id)
  end

  defp observe(step, context),
    do: TestEvidence.measure(step.id, context.obligations, context.command)

  defp inputs(challenge) do
    %{
      "project" => to_string(Mix.Project.config()[:app]),
      "toolchain" => %{
        "elixir" => System.version(),
        "otp" => System.otp_release(),
        "environment" => to_string(Mix.env()),
        "target" => to_string(Mix.target()),
        "seed" => 0,
        "providers" => providers()
      },
      "policy" => digest(@policy),
      "fixtures" => digest(@fixtures),
      "verifiers" => digest(["test/**/*_test.exs"]),
      "challenge" => Map.take(challenge || %{}, @challenge_keys)
    }
  end

  defp providers do
    [
      __MODULE__,
      Comparison,
      Observation,
      Standard,
      Standard.Requirement,
      Behavior,
      Plumbline.Plugins.Obligations,
      Credo,
      LookupChallenge,
      TestEvidence,
      Plumbline.Plugins.Inventory,
      Plumbline.TestEvents,
      Plumbline.TestEvents.All
    ]
    |> Enum.map(& &1.module_info(:md5))
    |> Evidence.digest()
  end

  defp digest(patterns) do
    patterns
    |> Enum.flat_map(&Path.wildcard(&1, match_dot: true))
    |> Enum.filter(&File.regular?/1)
    |> Enum.sort()
    |> Enum.map(&{&1, Evidence.digest(File.read!(&1))})
    |> Evidence.digest()
  end

  defp read(nil), do: nil

  defp read(path) do
    with {:ok, text} <- File.read(path),
         {:ok, data} when is_map(data) <- JSON.decode(text) do
      data
    else
      _ -> Mix.raise("Cannot read a JSON object from #{path}.")
    end
  end
end
