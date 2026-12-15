defmodule Plumbline do
  @moduledoc "Measure the quality of a Mix project and protect its progress."

  alias Plumbline.Climb
  alias Plumbline.Evidence
  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Plugin
  alias Plumbline.Runner
  alias Plumbline.Standards

  @doc "Read the current plan and the last matching CI evidence without running checks."
  @spec report() :: Ladder.report()
  def report do
    plan = Plan.current()
    {measurement, doctor} = Evidence.read(plan)
    Ladder.assess(plan, measurement, Lock.read(), doctor)
  end

  @doc "Measure all enabled checks. Return blocking failures and advisory findings separately."
  @spec ci() :: Ladder.report()
  def ci, do: Runner.run(Plan.current(), &System.cmd/3)

  @doc "Preview available protection and up to five repairs in priority order."
  @spec climb() :: String.t()
  def climb, do: Climb.preview(report())

  @doc """
  Preview up to `limit` repairs, or return a candidate lock as text.
  Use `propose: true` for the highest measured standard or supply its name.
  """
  @spec climb(keyword()) :: String.t() | {:ok, String.t()} | {:error, String.t()}
  def climb([]), do: climb()
  def climb(limit: limit) when is_integer(limit) and limit > 0, do: Climb.preview(report(), limit)

  def climb(propose: target) when is_atom(target) or is_binary(target),
    do: Lock.propose(report(), target)

  def climb(_), do: {:error, "Use a positive limit or propose a named standard."}

  @doc "Run every enabled check and return the names of the checks that failed."
  @spec review(([String.t()] -> non_neg_integer()), Plan.t()) :: [String.t()]
  def review(run, plan \\ Plan.current()) do
    for {args, _} <- commands(plan), run.(args) != 0, do: name(args)
  end

  @doc "Return the check name for a Mix command."
  @spec name(nonempty_list(String.t())) :: String.t()
  def name(["credo" | _] = args) do
    if args == extra_credo_args(), do: "credo.extra", else: "credo"
  end

  def name(["plumbline.step", step | _]), do: step
  def name(["plumbline.api.check" | _]), do: "api"
  def name(["plumbline.coverage", _]), do: "coverage"
  def name([name | _]), do: name

  @doc "Return the commands and standards that apply to this project."
  @spec checks() :: [Plugin.command()]
  def checks, do: commands(Plan.current())

  @doc "Return the baseline plus a specific selection of plugins for a standalone preview."
  @spec checks([atom()]) :: [Plugin.command()]
  def checks(plugins), do: commands(preview(plugins))

  defp commands(plan) do
    tasks = for {_, _, {_, _} = task} <- plan, do: task
    packs = for {_, _, {:credo, app, checks}} <- plan, do: "#{app} (#{length(checks)})"

    case packs do
      [] ->
        tasks

      _ ->
        [{extra_credo_args(), Enum.join(packs, ", ")} | tasks]
    end
  end

  defp extra_credo_args do
    path = Application.app_dir(:plumbline, "priv/credo.exs")
    ["credo", "--strict", "--format", "oneline", "--config-file", path]
  end

  @doc "Build the selected Credo rules for the separate strict pass."
  @spec credo_rules() :: [{module(), keyword()}]
  def credo_rules, do: rules_for(Plan.current())

  @doc "Build rules from a specific selection of plugins."
  @spec credo_rules([atom()]) :: [{module(), keyword()}]
  def credo_rules(plugins), do: rules_for(preview(plugins))

  @doc "Validate and deduplicate the Credo modules selected by the effective plan."
  @spec rules_for(Plan.t()) :: [{module(), keyword()}]
  def rules_for(plan) do
    for {_, _, {:credo, app, checks}} <- plan, check <- checks, uniq: true do
      unless Code.ensure_loaded?(check) and function_exported?(check, :base_priority, 0) do
        Mix.raise(
          "Missing Credo check #{inspect(check)}. Add or update #{inspect(app)} in mix.exs."
        )
      end

      # Credo assigns exit status zero to unknown categories such as :refactoring.
      {check, exit_status: 1}
    end
  end

  defp preview(plugins) when is_list(plugins) do
    baseline =
      Enum.map(
        Standards.keys() -- [:format, :compile, :unused_deps, :package_rules, :inventory],
        &Plugin.module/1
      )

    extra = plugins |> Enum.map(&Plugin.module/1) |> Enum.uniq()
    for plugin <- (extra -- baseline) ++ baseline, do: {plugin, "preview", Plugin.resolve(plugin)}
  end

  defp preview(_), do: Mix.raise("Expected a list of Plumbline plugins.")
end
