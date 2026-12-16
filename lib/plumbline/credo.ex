defmodule Plumbline.Credo do
  @moduledoc """
  The plumbline.credo rule pack and its shared strict pass.

  Add each local check once, in execution order, to rules/0. The host keeps
  its own Credo command. The extra pass uses only the parent's selected rules.
  """

  alias Plumbline.Credo.Check.Refactor.MaxFileLength
  alias Plumbline.Plugin.Spec

  @type pack :: {:credo, atom(), nonempty_list(module())}

  @doc "The ordered default rules owned by Plumbline."
  @spec rules() :: nonempty_list(module())
  def rules, do: [MaxFileLength]

  @doc "Apply pack exclusions and reject unknown or empty selections."
  @spec configure(pack(), keyword()) :: pack()
  def configure({:credo, app, checks}, settings) do
    excluded = Keyword.validate!(settings, exclude: [])[:exclude]
    key = if app == :maintainability, do: :plumbline_credo, else: app

    unless is_list(excluded) and Enum.all?(excluded, &(&1 in checks)) do
      Mix.raise("Unknown Credo rule in .plumbline.exs for #{label(app)}.")
    end

    case Enum.reject(checks, &(&1 in excluded)) do
      [] ->
        Mix.raise(
          "All rules excluded. Set #{key}: false in .plumbline.exs to disable the plugin."
        )

      selected ->
        {:credo, app, selected}
    end
  end

  @doc "Identify the local pack independently of its original configuration key."
  @spec label(atom()) :: String.t()
  def label(:maintainability), do: "plumbline.credo"
  def label(key), do: inspect(key)

  @doc "Show the number of rules contributed by this pack."
  @spec description([module()]) :: String.t()
  def description([_]), do: "1 Credo rule"
  def description(checks), do: "#{length(checks)} Credo rules"

  @doc "Disabling the host check also disables all rule contributions."
  @spec prepare(Plumbline.Plan.t()) :: Plumbline.Plan.t()
  def prepare(entries) do
    if match?({:credo, _, nil}, List.keyfind(entries, :credo, 0)) do
      Enum.map(entries, fn
        {name, _, {:credo, _, _}} -> {name, "credo disabled", nil}
        entry -> entry
      end)
    else
      entries
    end
  end

  @doc "Replace pack entries with one strict command before execution."
  @spec commands(Plumbline.Plan.t()) :: Plumbline.Plan.t()
  def commands(plan) do
    {packs, tasks} = Enum.split_with(plan, &match?({_, _, {:credo, _, _}}, &1))

    case packs do
      [] -> tasks
      _ -> [{:maintainability, "rule packs", extra(packs)} | tasks]
    end
  end

  defp extra(packs) do
    labels = for {_, _, {:credo, app, checks}} <- packs, do: "#{app} (#{length(checks)})"
    selected = rules_for(packs)
    names = Enum.map_join(selected, "\n", fn {rule, _} -> Atom.to_string(rule) end)

    %Spec{
      args: args(),
      description: Enum.join(labels, ", "),
      env: [{"PLUMBLINE_CREDO_RULES", names}]
    }
  end

  @doc "Return the public command arguments for this installation."
  @spec args() :: nonempty_list(String.t())
  def args do
    path = Application.app_dir(:plumbline, "priv/credo.exs")
    ["credo", "--strict", "--format", "oneline", "--config-file", path]
  end

  @doc "Validate each rule at its source and keep the first occurrence."
  @spec rules_for(Plumbline.Plan.t()) :: [{module(), keyword()}]
  def rules_for(plan) do
    for {_, _, {:credo, app, checks}} <- plan, check <- checks, uniq: true do
      unless Code.ensure_loaded?(check) and function_exported?(check, :base_priority, 0) and
               function_exported?(check, :run, 2) do
        Mix.raise(
          "Missing Credo check #{inspect(check)}. Add or update #{label(app)} in mix.exs."
        )
      end

      # Credo assigns exit status zero to unknown categories such as :refactoring.
      {check, exit_status: 1}
    end
  end
end
