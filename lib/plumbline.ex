defmodule Plumbline do
  @moduledoc "Measure the quality of a Mix project and protect its progress."

  alias Plumbline.API
  alias Plumbline.Catalog
  alias Plumbline.Evidence
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugin
  alias Plumbline.Report
  alias Plumbline.Runner

  @doc "Read the current plan and the last matching CI evidence without running checks."
  @spec report() :: Ladder.report()
  def report do
    plan = Plan.current()
    measurement = Evidence.read(plan)
    lock = Lock.read()
    Ladder.evaluate(plan, measurement, lock, API.contracts(lock[:api]))
  end

  @doc "Measure all enabled checks. Return blocking failures and advisory findings separately."
  @spec ci() :: Ladder.report()
  def ci, do: Runner.run(Plan.current(), &System.cmd/3)

  @doc "Preview available protection and up to five repairs in priority order."
  @spec climb() :: String.t()
  def climb, do: Report.preview(report())

  @doc """
  Preview up to `limit` repairs, or return a candidate lock as text.
  Use `propose: true` for the highest measured standard or supply its name.
  """
  @spec climb(keyword()) :: String.t() | {:ok, String.t()} | {:error, String.t()}
  def climb([]), do: climb()

  def climb(limit: limit) when is_integer(limit) and limit > 0,
    do: Report.preview(report(), limit)

  def climb(propose: target) when is_atom(target) or is_binary(target),
    do: Lock.propose(report(), target)

  def climb(_), do: {:error, "Use a positive limit or propose a named standard."}

  @doc "Collect nonzero statuses from an arguments-only callback. Use ci/0 for plugin results."
  @spec review(([String.t()] -> non_neg_integer()), Plan.t()) :: [String.t()]
  def review(run, plan \\ Plan.current()) do
    for {_, _, check} = entry <- Catalog.commands(plan),
        check != nil,
        run.(args(check)) != 0,
        do: Catalog.id(entry)
  end

  defp args({args, _description}), do: args
  defp args(%{args: args}), do: args

  @doc "Return the check name for a Mix command."
  @spec name(nonempty_list(String.t())) :: String.t()
  defdelegate name(args), to: Catalog

  @doc "Return the commands and standards that apply to this project."
  @spec checks() :: [Plugin.command()]
  def checks, do: commands(Plan.current())

  @doc "Return the baseline plus a specific selection of plugins for a standalone preview."
  @spec checks([atom()]) :: [Plugin.command()]
  def checks(plugins), do: commands(Plan.preview(plugins))

  defp commands(plan) do
    for item <- Plan.executions(plan), do: {item.spec.args, item.spec.description}
  end

  @doc "Build the selected Credo rules for the separate strict pass."
  @spec credo_rules() :: [{module(), keyword()}]
  def credo_rules, do: rules_for(Plan.current())

  @doc "Build rules from a specific selection of plugins."
  @spec credo_rules([atom()]) :: [{module(), keyword()}]
  def credo_rules(plugins), do: rules_for(Plan.preview(plugins))

  @doc "Validate and deduplicate the Credo modules selected by the effective plan."
  @spec rules_for(Plan.t()) :: [{module(), keyword()}]
  defdelegate rules_for(plan), to: Catalog
end
