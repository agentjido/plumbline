defmodule Plumbline.Plugins.PlumblineCredo do
  @moduledoc "Run Plumbline rules and selected dependency rules in one strict Credo command."
  @behaviour Plumbline.Plugin

  alias Plumbline.Contract.{Context, Spec}
  alias Plumbline.Credo.MaxFileLength

  @local [MaxFileLength]
  # See docs/credo.md for upstream authors, sources and licenses.
  @packages [
    credo_contrib: [
      CredoContrib.Check.EmptyDocString,
      CredoContrib.Check.WithBareVariableMatch,
      CredoContrib.Check.PublicPrivateFunctionName
    ],
    credo_naming: [CredoNaming.Check.Consistency.ModuleFilename],
    ex_slop: [
      ExSlop.Check.Warning.BlanketRescue,
      ExSlop.Check.Warning.PathExpandPriv,
      ExSlop.Check.Warning.DualKeyAccess,
      ExSlop.Check.Refactor.WithIdentityElse,
      ExSlop.Check.Refactor.IdentityMap,
      ExSlop.Check.Refactor.UseMapJoin,
      ExSlop.Check.Refactor.GraphemesLength,
      ExSlop.Check.Refactor.LengthInGuard,
      ExSlop.Check.Readability.NarratorDoc,
      ExSlop.Check.Readability.StepComment
    ],
    jump_credo_checks: [
      Jump.CredoChecks.AvoidLoggerConfigureInTest,
      Jump.CredoChecks.DoctestIExExamples,
      Jump.CredoChecks.UndeclaredExternalResource,
      Jump.CredoChecks.NoWordSigilInterpolation,
      Jump.CredoChecks.WeakAssertion
    ],
    lex_credo: [
      LexCredo.Check.Warning.NoProcessSleepInTests,
      LexCredo.Check.Warning.UseStartSupervised,
      LexCredo.Check.Warning.NoEnumAllAssert,
      LexCredo.Check.Warning.NonBooleanWithStrictOperator
    ],
    oeditus_credo: [
      OeditusCredo.Check.Refactoring.AvoidUnawaitedTaskAsync,
      OeditusCredo.Check.Refactoring.PreferTaggedTuplesForErrors,
      OeditusCredo.Check.Refactoring.PreferListPrepend,
      OeditusCredo.Check.Refactoring.PreferStringBoundariesOverRegex,
      OeditusCredo.Check.Security.UnsafeDeserialization
    ]
  ]

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(context, opts) do
    options = Keyword.validate!(opts, packages: [], rules: [], exclude: [])

    unless Keyword.keyword?(options[:packages]),
      do: Mix.raise("Expected a keyword list for plumbline_credo packages.")

    packages = Keyword.validate!(options[:packages], Keyword.keys(@packages))

    upstream =
      for {app, checks} <- @packages,
          enabled?(app, packages, context.deps),
          rule <- checks,
          do: rule

    rules = select(@local ++ upstream, options[:rules], options[:exclude])
    path = Application.app_dir(:plumbline, "priv/credo.exs")
    revisions = Enum.map(rules, &revision!(context, &1))
    names = Enum.map_join(rules, "\n", &Atom.to_string/1)

    {:ok,
     %Spec{
       output: :json,
       args: ["credo", "--strict", "--format", "oneline", "--config-file", path],
       description:
         "#{length(rules)} Credo " <> if(length(rules) == 1, do: "rule", else: "rules"),
       env: [{"PLUMBLINE_CREDO_RULES", names}],
       inputs: [path: path],
       settings: %{rules: revisions}
     }}
  end

  @impl true
  defdelegate decode(spec, execution), to: Plumbline.Plugins.Credo

  @impl true
  defdelegate summary(actions), to: Plumbline.Plugins.Credo

  defp enabled?(app, packages, deps) do
    case Keyword.get(packages, app, app in deps) do
      value when is_boolean(value) -> value
      _ -> Mix.raise("Expected a boolean for #{app} in plumbline_credo packages.")
    end
  end

  defp select(defaults, extra, exclude) do
    unless is_list(extra) and is_list(exclude) and Enum.all?(extra ++ exclude, &is_atom/1),
      do: Mix.raise("Expected lists of Credo rule modules for rules and exclude.")

    rules = Enum.uniq(defaults ++ extra)

    unless Enum.all?(exclude, &(&1 in rules)),
      do: Mix.raise("Unknown Credo rule in plumbline_credo exclusions.")

    case rules -- Enum.uniq(exclude) do
      [] -> Mix.raise("All rules excluded. Set plumbline_credo: false to disable the check.")
      selected -> selected
    end
  end

  # Include compiled rules in the plan fingerprint, even for local path dependencies.
  defp revision!(context, rule) do
    unless Context.load_module?(context, rule) and function_exported?(rule, :base_priority, 0) and
             function_exported?(rule, :run, 2) do
      Mix.raise(
        "Missing Credo check #{inspect(rule)}. Check your dependencies and plumbline_credo settings."
      )
    end

    {rule, rule.module_info(:md5)}
  end
end
