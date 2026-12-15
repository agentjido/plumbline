defmodule Plumbline.Runner do
  @moduledoc "Run checks in isolated Mix processes and record local measurements."

  alias Plumbline.DoctorReporter
  alias Plumbline.Evidence
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugins.Coverage
  alias Plumbline.Standards

  @doc "Run all checks in the resolved plan, then assess the package against the ladder."
  @spec run(Plan.t(), function()) :: Ladder.report()
  def run(plan, command) do
    if Enum.all?(plan, &is_nil(elem(&1, 2))), do: Mix.raise("No Plumbline checks are enabled.")

    lock = Lock.read()
    key = Evidence.fingerprint(plan)
    protected = lock[:through]

    {failures, doctor} =
      DoctorReporter.collect(fn id ->
        Plumbline.review(&check(&1, plan, command, protected, id), plan)
      end)

    pct = if enabled?(List.keyfind(plan, :coverage, 0)), do: Coverage.measurement()
    Evidence.save(key, failures, pct, doctor)

    Ladder.assess(plan, {:measured, failures, pct}, lock, doctor)
  end

  defp enabled?({:coverage, _, {_, _}}), do: true
  defp enabled?(_), do: false

  defp check(args, plan, command, protected, id) do
    name = Plumbline.name(args)
    advisory = Standards.advisory?(name, protected)
    label = if advisory, do: "#{name} · advisory", else: name
    Mix.shell().info("Plumbline · #{label}#{minimum(args)}")
    status = execute(args, plan, command, id)

    if status != 0 do
      result = if advisory, do: "advisory", else: "failed"
      Mix.shell().info("Plumbline · #{name} #{result} (check exit #{status})")
    end

    status
  end

  defp minimum(["plumbline.coverage", threshold]), do: " · minimum #{threshold}%"
  defp minimum(_), do: ""

  # A check can halt its VM. Keep each exit status separate.
  defp execute(["plumbline.coverage", _] = args, _plan, command, _id) do
    {output, status} = command.("mix", args, env: test_env(), stderr_to_stdout: true)
    IO.write(output)
    Coverage.record(output, status)
  end

  defp execute(args, plan, command, id) do
    name = Plumbline.name(args)

    {_, status} =
      command.("mix", args,
        env: environment(name, plan, id),
        into: IO.stream(:stdio, :line),
        stderr_to_stdout: true
      )

    status
  end

  defp environment("api", _plan, _id), do: test_env()

  defp environment("doctor", _plan, id),
    do: [{"MIX_ENV", to_string(Mix.env())}, {"PLUMBLINE_DOCTOR_RUN", id}]

  defp environment(name, plan, _id),
    do: [{"MIX_ENV", to_string(Mix.env())} | credo_env(name, plan)]

  # The parent owns the approved lock. Nested Mix projects have their own baselines.
  defp test_env do
    env = [{"MIX_ENV", "test"}]
    if System.get_env("PLUMBLINE_BASE_LOCK"), do: [{"PLUMBLINE_BASE_LOCK", nil} | env], else: env
  end

  # Pass the resolved selection to the child VM without evaluating project overrides twice.
  defp credo_env("credo.extra", plan) do
    modules =
      Enum.map_join(Plumbline.rules_for(plan), "\n", fn {rule, _} -> Atom.to_string(rule) end)

    [{"PLUMBLINE_CREDO_RULES", modules}]
  end

  defp credo_env(_, _), do: []
end
