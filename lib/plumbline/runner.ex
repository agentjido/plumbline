defmodule Plumbline.Runner do
  @moduledoc "Run checks in isolated Mix processes and record local measurements."

  alias Plumbline.API
  alias Plumbline.DoctorReporter
  alias Plumbline.Evidence
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugins.Coverage
  alias Plumbline.Standards

  @type result :: %{
          id: String.t(),
          exit_code: non_neg_integer(),
          coverage: float() | nil,
          findings: [String.t()]
        }

  @doc "Run all checks in the resolved plan, then assess the package against the ladder."
  @spec run(Plan.t(), function()) :: Ladder.report()
  def run(plan, command) do
    checks = Plan.executions(plan)
    if checks == [], do: Mix.raise("No Plumbline checks are enabled.")

    lock = Lock.read()
    key = Evidence.fingerprint(plan)
    results = Enum.map(checks, &check(&1, plan, command, lock[:through]))
    failures = for result <- results, result.exit_code != 0, do: result.id
    pct = Enum.find_value(results, & &1.coverage)
    doctor = for %{id: "doctor", findings: rows} <- results, row <- rows, do: row

    Evidence.save(key, failures, pct, doctor)
    Ladder.assess(plan, {:measured, failures, pct}, lock, doctor, API.contracts(lock[:api]))
  end

  @spec check(Plan.execution(), Plan.t(), function(), atom() | nil) :: result()
  defp check(%{id: name} = item, plan, command, protected) do
    advisory = Standards.advisory?(name, protected)
    label = if advisory, do: "#{name} · advisory", else: name
    Mix.shell().info("Plumbline · #{label}#{minimum(item)}")
    result = execute(item, plan, command)

    if result.exit_code != 0 do
      verdict = if advisory, do: "advisory", else: "failed"
      Mix.shell().info("Plumbline · #{name} #{verdict} (check exit #{result.exit_code})")
    end

    result
  end

  defp minimum(%{id: "coverage", args: [_, threshold]}), do: " · minimum #{threshold}%"
  defp minimum(_), do: ""

  # A check can halt its VM. Keep each exit status and measurement together.
  defp execute(%{id: "coverage", args: args}, _plan, command) do
    {output, status} = command.("mix", args, env: test_env(), stderr_to_stdout: true)
    IO.write(output)
    {code, pct} = Coverage.capture(output, status)
    %{id: "coverage", exit_code: code, coverage: pct, findings: []}
  end

  defp execute(%{id: "doctor", args: args}, _plan, command) do
    {code, findings} =
      DoctorReporter.collect(fn id ->
        stream(command, args, [{"MIX_ENV", to_string(Mix.env())}, {"PLUMBLINE_DOCTOR_RUN", id}])
      end)

    %{id: "doctor", exit_code: code, coverage: nil, findings: findings}
  end

  defp execute(%{id: name, args: args}, plan, command) do
    env =
      if name == "api",
        do: test_env(),
        else: [{"MIX_ENV", to_string(Mix.env())} | credo_env(name, plan)]

    %{id: name, exit_code: stream(command, args, env), coverage: nil, findings: []}
  end

  defp stream(command, args, env) do
    {_, status} =
      command.("mix", args, env: env, into: IO.stream(:stdio, :line), stderr_to_stdout: true)

    status
  end

  # The parent owns the approved lock. Nested Mix projects have their own baselines.
  defp test_env do
    env = [{"MIX_ENV", "test"}]
    if System.get_env("PLUMBLINE_BASE_LOCK"), do: [{"PLUMBLINE_BASE_LOCK", nil} | env], else: env
  end

  # Pass the resolved selection to the child VM without evaluating project overrides twice.
  defp credo_env("credo.extra", plan) do
    modules =
      Enum.map_join(Plan.rules_for(plan), "\n", fn {rule, _} -> Atom.to_string(rule) end)

    [{"PLUMBLINE_CREDO_RULES", modules}]
  end

  defp credo_env(_, _), do: []
end
