defmodule Mix.Tasks.Plumbline.Ci do
  use Mix.Task
  alias Plumbline.Plan
  alias Plumbline.Repairs
  alias Plumbline.Report
  alias Plumbline.Runner
  alias Plumbline.Standards

  @shortdoc "Run Plumbline checks for CI or a Git hook"
  @moduledoc """
  Measure all enabled checks. Enforce the accepted standard and independent checks.
  Use `--required` to skip checks above the approved standard. Run the test suite
  separately if coverage is advisory. Partial runs do not update saved evidence.
  Without a lock, require every enabled check. Exit with 0 on success or 1 on failure.
  """

  @impl true
  @spec run([String.t()]) :: :ok
  def run([]), do: finish(Plumbline.ci())
  def run(["--required"]), do: finish(Runner.run_required(&System.cmd/3))
  def run(_args), do: Mix.raise("Usage: mix plumbline.ci [--required]")

  @doc "Execute a resolved plan with a command runner and fail after all checks finish."
  @spec run_plan(Plan.t(), function()) :: :ok
  def run_plan(plan, command), do: finish(Runner.run(plan, command))

  defp finish(report) do
    if report.advisories != [] do
      Mix.shell().info(
        "Advisory above #{Standards.title(report.protected)} · #{Enum.join(report.advisories, ", ")}"
      )
    end

    verdict(report)
  end

  defp verdict(%{failures: [], protected: nil}),
    do: Mix.shell().info("Plumbline passed all checks.")

  defp verdict(%{failures: []} = report) do
    Mix.shell().info(
      "Plumbline passed protected #{Report.protection(report)}. Measured #{Standards.title(report.measured)}."
    )
  end

  defp verdict(report) do
    summary = "Plumbline failed checks: #{Enum.join(report.failures, ", ")}"
    details = if "standard.lock" in report.failures, do: regressions(report), else: []
    errors = api_errors(report) ++ Repairs.behavior_actions(report.behavior) ++ details
    Mix.raise(Enum.join([summary | errors], "\n"), exit_status: 1)
  end

  defp api_errors(%{api: %{status: :changed}}),
    do: ["Restore the approved API tests in test/plumbline or request review of the change."]

  defp api_errors(%{api: %{status: :protected, result: :unverified}}),
    do: ["The protected API check did not run."]

  defp api_errors(_), do: []

  # A disabled check can break the lock without producing any child output.
  defp regressions(report) do
    gaps =
      for {id, title, problems} <- report.standards,
          Standards.covers?(report.protected, id),
          problem <- problems do
        "  #{title} · #{problem}"
      end

    [
      "Protected #{Standards.title(report.protected)}, measured #{Standards.title(report.measured)}."
      | report.policy_changes ++ gaps
    ]
  end
end
