# See docs/credo.md for upstream authors, sources and licenses.
packages = [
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

deps = Mix.Project.config()[:deps] |> Enum.map(&elem(&1, 0))
upstream = for {app, rules} <- packages, app in deps, rule <- rules, do: rule

checks =
  for rule <- [Plumbline.Credo.MaxFileLength | upstream] do
    unless Code.ensure_loaded?(rule) and function_exported?(rule, :run, 2),
      do: Mix.raise("Missing Credo check #{inspect(rule)}. Check the project's dependencies.")

    {rule, [exit_status: 1]}
  end

%{configs: [%{name: "default", checks: %{enabled: checks}}]}
