defmodule Plumbline.Tune do
  @moduledoc "Measure the project plan without changing its targets, baseline or approved lock."

  alias Plumbline.API
  alias Plumbline.Behavior
  alias Plumbline.Catalog
  alias Plumbline.Contract.Observation
  alias Plumbline.Digest
  alias Plumbline.Evidence
  alias Plumbline.Executor
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Measurement
  alias Plumbline.Plan
  alias Plumbline.Plugins.{Coverage, Credo, DefectChallenge, TestEvidence}
  alias Plumbline.Standards
  alias Plumbline.Tune.{Comparison, Project}

  @providers [
    __MODULE__,
    Comparison,
    Project,
    Plumbline,
    Plumbline.Assessment,
    Plumbline.Standard,
    Plumbline.Check,
    Measurement,
    Catalog,
    Standards,
    TestEvidence,
    DefectChallenge,
    Observation,
    Executor
  ]

  @doc "Run all objectives, a cumulative target or a single measurement."
  @spec run(keyword()) :: map()
  def run(opts \\ []) do
    through = target(opts[:through], opts[:only])
    baseline = read(opts[:against])
    challenge = read(opts[:challenge])
    reference = if challenge || opts[:only] == "defect_detection", do: DefectChallenge.reference()
    lock = Lock.read()
    plan = Plan.current()
    manifest = Evidence.manifest(plan)
    snapshot = Evidence.snapshot(manifest)

    standard =
      Project.for_project(plan, reference: reference, floor: lock[:floor], only: opts[:only])

    policy = Lock.policy(plan, nil)
    steps = select(standard.steps, opts[:only], through)
    command = Keyword.get(opts, :command, &System.cmd/3)

    context = %{
      checks: Map.new(Plan.executions(plan), &{&1.id, &1}),
      command: command,
      obligations: standard.obligations,
      proofs: proofs(steps, standard.obligations, command),
      challenge: challenge,
      reference: reference,
      snapshot: snapshot
    }

    rows = for {step, order} <- steps, do: measure(step, order, context, policy)
    Evidence.verify!(plan, manifest, lock)

    %{
      "schema_version" => 2,
      "standard" => %{
        "id" => to_string(standard.id),
        "version" => standard.version,
        "digest" =>
          Digest.hash(
            {standard.steps, policy, standard.obligations.requirements,
             standard.obligations.exclusions}
          )
      },
      "api" => contract(API.contracts(lock[:api])),
      "behavior" => contract(Behavior.contracts(lock[:behavior])),
      "protected" => lock[:through] && to_string(lock[:through]),
      "policy_changes" => Lock.changes(lock, policy),
      "snapshot" => snapshot,
      "inputs" => inputs(manifest, challenge),
      "scope" => opts[:only] || if(through, do: "through", else: "all"),
      "through" => opts[:through],
      "complete" => nil,
      "objectives" => rows
    }
    |> Comparison.compare(baseline)
    |> summarize()
  end

  defp target(nil, _), do: nil
  defp target(name, nil), do: Standards.resolve(name) || Mix.raise("Unknown target #{name}.")
  defp target(_, _), do: Mix.raise("Choose --only or --through.")

  defp proofs(steps, scope, command) do
    if Enum.any?(steps, fn {step, _} -> step.id in [:obligation_tests, :defect_detection] end),
      do: TestEvidence.measure(:obligation_tests, scope, command)
  end

  defp contract(item),
    do: %{"count" => item.count, "status" => to_string(item.status), "digest" => item.digest}

  defp select(steps, only, through) do
    selected =
      for {step, order} <- Enum.with_index(steps, 1),
          is_nil(only) or only == Project.name(step.id),
          not Standards.advisory?(Standards.task(step.id), through),
          do: {step, order}

    if selected == [], do: Mix.raise("Unknown or disabled step #{only}.")
    selected
  end

  defp measure(step, order, context, policy) do
    key = if step.id in [:obligation_tests, :defect_detection], do: :obligations, else: step.id
    task = Standards.task(key)
    check = context.checks[task]
    observation = observe(step.id, check, context)
    revisions = if check, do: Catalog.revisions([{key, "", check.spec}]), else: []
    identity = Digest.hash({policy["check " <> URI.encode(task)], revisions})

    step
    |> Project.assess(observation)
    |> Map.merge(%{"order" => order, "policy" => identity})
    |> enforce(check, step.id)
    |> inventory()
  end

  defp enforce(%{"status" => "pass"} = row, %{spec: spec}, key) do
    cond do
      row["evidence"]["metrics"]["exit_code"] not in [0, nil] ->
        %{row | "status" => "fail"}

      key != :coverage and Ladder.gap(key, {"", spec}, nil, nil) != nil ->
        Map.merge(row, %{"status" => "fail", "reason" => "nonstandard_settings"})

      true ->
        row
    end
  end

  defp enforce(row, _, _), do: row

  defp inventory(%{"id" => id} = row) when id in ~w(tests obligation_tests) do
    cases = row["evidence"]["cases"]
    counts = Enum.frequencies_by(cases, & &1["status"])
    ids = Digest.hash(Enum.map(cases, &{&1["id"], &1["obligation"]}))
    Map.merge(row, %{"counts" => counts, "inventory" => ids})
  end

  defp inventory(row), do: row

  defp summarize(%{"scope" => scope} = report) when scope in ~w(all through) do
    met =
      report["behavior"]["status"] != "changed" and report["api"]["status"] != "changed" and
        report["policy_changes"] == [] and report["inputs"]["tracked"] and
        report["comparison"]["status"] != "incomparable" and
        Enum.all?(report["objectives"], &passed?/1)

    summary = Map.put(report, "objectives", Enum.map(report["objectives"], &compact/1))

    if scope == "all",
      do: %{summary | "complete" => met},
      else: Map.put(summary, "target_met", met)
  end

  defp summarize(report), do: report

  defp passed?(row),
    do: row["status"] == "pass" and row["preservation"]["status"] in [nil, "pass"]

  defp compact(%{"id" => "tests"} = row) do
    update_in(row, ["evidence", "cases"], &Enum.reject(&1, fn c -> c["status"] == "pass" end))
  end

  defp compact(row), do: row

  defp observe(:obligation_tests, _, context), do: context.proofs

  defp observe(:defect_detection, _, c),
    do: DefectChallenge.measure(c.challenge, c.snapshot, c.reference, c.obligations, c.proofs)

  defp observe(key, _, context) when key in [:tests, :obligations],
    do: TestEvidence.measure(key, context.obligations, context.command)

  defp observe(key, nil, _),
    do: %Observation{
      status: :unavailable,
      findings: ["Required check #{key} is disabled or unavailable"]
    }

  defp observe(key, check, context) when key in [:credo, :plumbline_credo],
    do: Credo.measure(check.spec, context.command)

  defp observe(:coverage, check, context), do: Coverage.measure(check.spec, context.command)

  defp observe(_, check, context) do
    result = Executor.run(check, context.command, :stderr)
    findings = Enum.map(result.findings, &Map.delete(&1, "repair"))

    %Observation{
      metrics: Map.put(result.metrics, "exit_code", result.exit_code),
      findings: findings
    }
  end

  defp inputs(manifest, challenge) do
    groups = Enum.group_by(manifest.files, fn {path, _} -> role(path) end)

    %{
      "project" => to_string(Mix.Project.config()[:app]),
      "tracked" => manifest.complete?,
      "toolchain" => %{
        "elixir" => System.version(),
        "otp" => System.otp_release(),
        "environment" => to_string(Mix.env()),
        "target" => to_string(Mix.target()),
        "seed" => 0,
        "providers" => Digest.hash(Enum.map(@providers, & &1.module_info(:md5)))
      },
      "policy" => Digest.hash({groups[:policy], manifest.env}),
      "implementation" => Digest.hash(groups[:implementation]),
      "specification" => Digest.hash(groups[:specification]),
      "fixtures" => Digest.hash(groups[:fixtures]),
      "verifiers" => Digest.hash(groups[:verifiers]),
      "challenge" =>
        Map.take(challenge || %{}, ~w(challenge_digest obligation_revision fixture_digest))
    }
  end

  defp role("test/plumbline/standard.exs"), do: :specification
  defp role("test/test_helper.exs"), do: :policy

  defp role("test/" <> path) do
    cond do
      String.starts_with?(path, ["plumbline/behavior/", "contracts/features/"]) and
          String.ends_with?(path, ".feature") ->
        :specification

      String.ends_with?(path, ".obligations.md") ->
        :specification

      String.ends_with?(path, "_test.exs") ->
        :verifiers

      true ->
        :fixtures
    end
  end

  # Use each resolved check's settings so an unrelated override cannot erase a delta.
  defp role(path)
       when path in ~w(.plumbline.exs .formatter.exs .credo.exs config/.credo.exs .reach.exs),
       do: :settings

  defp role("." <> _), do: :policy
  defp role("config/" <> _), do: :policy
  defp role("$plumbline/" <> _), do: :policy
  defp role(path) when path in ~w(mix.exs mix.lock), do: :policy
  defp role(_), do: :implementation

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
