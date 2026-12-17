defmodule Plumbline.Mutation do
  @moduledoc """
  Test the project's proof suite against single changes. Only the explicit
  challenge command starts a mutation worker. CI never reuses a stored verdict.
  """

  alias Plumbline.{Evidence, Lock, Plan, Standard}
  alias Plumbline.Mutation.{Reports, Subject}
  alias Plumbline.Plugins.TestEvidence

  @doc "Check the proof inventory and run each selected group in its own test VM."
  @spec run([String.t()], keyword(), function()) :: [map()]
  def run(names, opts, command \\ &System.cmd/3) do
    plan = Plan.current()
    inputs = Evidence.manifest(plan)
    lock = Lock.read()

    fingerprint =
      Evidence.fingerprint(plan, inputs) || Mix.raise("Cannot identify project inputs.")

    scope = Standard.for_project(plan).obligations
    proofs = TestEvidence.measure(:obligation_tests, scope, command)
    groups = Subject.select!(scope, proofs, names, opts)

    for group <- groups do
      name = group["component"]
      Mix.shell().info("Testing #{name} with #{map_size(group["tests"])} proof(s)")
      report = execute!(group, command)
      Evidence.verify!(plan, inputs, lock)
      path = Reports.save!(report, fingerprint)
      Mix.shell().info(Reports.describe(report, path))
      report
    end
  end

  defp execute!(group, command) do
    token = Base.url_encode64(:crypto.strong_rand_bytes(18))
    dir = Path.join(System.tmp_dir!(), "plumbline-" <> token)
    File.mkdir!(dir)

    try do
      File.chmod!(dir, 0o700)
      File.write!(Path.join(dir, "request"), JSON.encode!(group))
      env = [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}, {"PLUMBLINE_WORKER", dir}]
      args = ["run", "--no-compile", "--no-deps-check", "-e", "Plumbline.Mutation.Worker.main()"]
      {log, code} = command.("mix", args, env: env, stderr_to_stdout: true)
      result!(group, Path.join(dir, "result"), code, log)
    after
      File.rm_rf!(dir)
    end
  end

  defp result!(group, file, code, log) do
    name = group["component"]
    if code != 0, do: Mix.raise("Worker for #{name} failed.\n#{String.slice(log, -2000, 2000)}")

    with {:ok, text} <- File.read(file),
         {:ok, %{"component" => ^name, "verified_original" => true} = report} <- JSON.decode(text),
         :ok <- Reports.validate(report, group) do
      report
    else
      _ -> Mix.raise("Incomplete result for #{name}. No report was saved.")
    end
  end
end
