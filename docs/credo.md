# Credo checks

## Local rules

Plumbline contributors maintain the [`plumbline.credo` pack](../lib/plumbline/credo.ex).
The checkout has no separate license file for these rules. The pack runs by
default at Readable, including in projects with no optional Credo dependencies.
The [original provider](../lib/plumbline/plugins/maintainability.ex) still returns
`{:credo, :maintainability, Plumbline.Credo.rules()}`.

| Rule and source | Pass criterion | What to review |
| --- | --- | --- |
| [`MaxFileLength`](../lib/plumbline/credo/check/refactor/max_file_length.ex) | At most 1,500 physical lines per file in the extra Credo pass. Only a first line that starts with `# @generated` marks generated code. | Check which responsibilities can change independently. Keep the public API stable. |

The diagnostic gives the file, first excess line, total, limit and excess.
A file with several modules gets one finding. Comments, docs and blank lines
count. Both LF and CRLF end a line. A final newline adds no extra line.

Use `[plumbline_credo: false]` in `.plumbline.exs` to disable the whole local
pack, including rules added later. The legacy key `:maintainability` has the
same effect. Using both keys is an error. A pack accepts `exclude:` with
a list of its rule modules. Unknown rules and removal of the last rule
are errors. With one local rule, disable its pack to omit it.

The project runs its own strict Credo configuration separately. Plumbline
validates the selected modules, keeps the first occurrence of each rule and
sends the ordered names to the [child configuration](../priv/credo.exs) in
`PLUMBLINE_CREDO_RULES`. All selected packs share one `credo.extra` result.
Each check gets `exit_status: 1` so a finding fails the extra run. Plumbline
skips this run if there are no rules. `[credo: false]` disables both runs.

## Add a local rule

1. Implement a `Credo.Check` under `lib/plumbline/credo/check/<category>/`.
   Give the issue a location and an action a maintainer can take.
2. Add its module once to [`Plumbline.Credo.rules/0`](../lib/plumbline/credo.ex).
   This list defines local rule order. Keep third-party checks in their
   package providers. The existing plugin and command run the new rule.
3. Add passing, failing and boundary cases under `test/plumbline/credo/`.
   Check the rule ID, location, message and suggested action. See the
   [file length tests](../test/plumbline/credo/max_file_length_test.exs) and
   [two-rule pack test](../test/plumbline/credo_test.exs).
4. Run `mix test test/plumbline/credo test/plumbline/credo_test.exs` and
   `mix plumbline.ci`. In a separate consumer, trigger only the new rule,
   exclude it by module and disable the local pack. Check that an upstream
   pack still runs after the opt-out.
5. Record scope, rationale, examples, source, author and license here.
   Review the effect on existing Readable consumers before release. New
   default rules can introduce findings during a package upgrade.

## Optional packages

Plumbline selects 28 checks from six Hex packages. The host installs each
package it uses. The rule implementations stay upstream. Plumbline contains
the selections and runs the checks without copying their source.

For a library, start with OeditusCredo and ExSlop. Add Jump and LexCredo
for tests, CredoContrib for API conventions and CredoNaming for file layout.
Review findings before changing public behavior. See the [setup](../README.md#credo-rules)
to enable a package or exclude individual rules.

The package links identify the tested Hex releases. Each rule and license
link points to the repository revision reviewed for this catalog.
The plugin name matches the Hex package name.

## [oeditus_credo 0.12.1](https://hex.pm/packages/oeditus_credo/0.12.1)

[Source](https://github.com/Oeditus/oeditus_credo/tree/c39d3575bcfe65921d7322bd3598ee04c5986403) by Oeditus Team. © 2026 Oeditus. [MIT](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/LICENSE).
[Plumbline selection](../lib/plumbline/plugins/oeditus_credo.ex)

| Rule | What to review |
| --- | --- |
| [`AvoidUnawaitedTaskAsync`](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/lib/credo/check/refactoring/avoid_unawaited_task_async.ex) | Find discarded asynchronous task handles. Decide who owns the result. |
| [`PreferTaggedTuplesForErrors`](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/lib/credo/check/refactoring/prefer_tagged_tuples_for_errors.ex) | Flag exception handling that converts an ordinary failure into a return value. |
| [`PreferListPrepend`](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/lib/credo/check/refactoring/prefer_list_prepend.ex) | Spot single-item appends. Preserve output order when changing an accumulator. |
| [`PreferStringBoundariesOverRegex`](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/lib/credo/check/refactoring/prefer_string_boundaries_over_regex.ex) | Identify literal prefix tests that can use `String.starts_with?/2`. |
| [`UnsafeDeserialization`](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/lib/credo/check/security/unsafe_deserialization.ex) | Review term decoding calls that omit `:safe`. Input trust still needs a separate review. |

## [ex_slop 0.4.5](https://hex.pm/packages/ex_slop/0.4.5)

[Source](https://github.com/elixir-vibe/ex_slop/tree/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04) by [Danila Poyarkov](https://github.com/dannote) and Elixir Vibe. © 2026 Danila Poyarkov. [MIT](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/LICENSE).
[Plumbline selection](../lib/plumbline/plugins/ex_slop.ex)

| Rule | What to review |
| --- | --- |
| [`BlanketRescue`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/warning/blanket_rescue.ex) | Flag broad rescues that discard the cause of an error. |
| [`PathExpandPriv`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/warning/path_expand_priv.ex) | Find paths to `priv` that depend on a source directory. |
| [`DualKeyAccess`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/warning/dual_key_access.ex) | Find repeated atom and string lookups for one key. Check how `false` is handled. |
| [`WithIdentityElse`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/refactor/with_identity_else.ex) | Review `with` branches that return the same value. Removing an incomplete `else` can change exception behavior. |
| [`IdentityMap`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/refactor/identity_map.ex) | Find mappings that return each input unchanged. Keep list conversion if the input is a stream. |
| [`UseMapJoin`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/refactor/use_map_join.ex) | Review a map followed by a join for a single traversal. |
| [`GraphemesLength`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/refactor/graphemes_length.ex) | Find code that builds a list of graphemes only to count them. |
| [`LengthInGuard`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/refactor/length_in_guard.ex) | Find guards that traverse the list to get its length. |
| [`NarratorDoc`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/readability/narrator_doc.ex) | Flag generic module descriptions that do not explain the contract. |
| [`StepComment`](https://github.com/elixir-vibe/ex_slop/blob/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04/lib/ex_slop/check/readability/step_comment.ex) | Review numbered comments that repeat the code. |

## [jump_credo_checks 0.7.1](https://hex.pm/packages/jump_credo_checks/0.7.1)

[Source](https://github.com/Jump-App/credo_checks/tree/2f260662f8e015bdc81fd03b55f14545e6323b59) by Jump and Tyler Young. © 2026 Jump. [MIT](https://github.com/Jump-App/credo_checks/blob/2f260662f8e015bdc81fd03b55f14545e6323b59/LICENSE).
[Plumbline selection](../lib/plumbline/plugins/jump_credo_checks.ex)

| Rule | What to review |
| --- | --- |
| [`AvoidLoggerConfigureInTest`](https://github.com/Jump-App/credo_checks/blob/2f260662f8e015bdc81fd03b55f14545e6323b59/lib/jump/credo_checks/avoid_logger_configure_in_test.ex) | Flag async tests that change global logger settings. |
| [`DoctestIExExamples`](https://github.com/Jump-App/credo_checks/blob/2f260662f8e015bdc81fd03b55f14545e6323b59/lib/jump/credo_checks/doctest_iex_examples.ex) | Check that interactive documentation examples have corresponding doctests. |
| [`UndeclaredExternalResource`](https://github.com/Jump-App/credo_checks/blob/2f260662f8e015bdc81fd03b55f14545e6323b59/lib/jump/credo_checks/undeclared_external_resource.ex) | Flag compile-time file reads that omit an external resource declaration. |
| [`NoWordSigilInterpolation`](https://github.com/Jump-App/credo_checks/blob/2f260662f8e015bdc81fd03b55f14545e6323b59/lib/jump/credo_checks/no_word_sigil_interpolation.ex) | Find interpolation in word sigils that can split one value into several words. |
| [`WeakAssertion`](https://github.com/Jump-App/credo_checks/blob/2f260662f8e015bdc81fd03b55f14545e6323b59/lib/jump/credo_checks/weak_assertion.ex) | Find assertions that say little about the expected result. |

## [lex_credo 0.5.0](https://hex.pm/packages/lex_credo/0.5.0)

[Source](https://github.com/sippy-platform/lex_credo/tree/233875da1c66f5623593bdc69a27f2a0d8c34098) by Sippy BV and Timothy Vanderaerden. © 2026 Sippy BV. [MIT](https://github.com/sippy-platform/lex_credo/blob/233875da1c66f5623593bdc69a27f2a0d8c34098/LICENSE).
[Plumbline selection](../lib/plumbline/plugins/lex_credo.ex)

| Rule | What to review |
| --- | --- |
| [`NoProcessSleepInTests`](https://github.com/sippy-platform/lex_credo/blob/233875da1c66f5623593bdc69a27f2a0d8c34098/lib/lex_credo/check/warning/no_process_sleep_in_tests.ex) | Flag sleeps and process liveness polls in tests. |
| [`UseStartSupervised`](https://github.com/sippy-platform/lex_credo/blob/233875da1c66f5623593bdc69a27f2a0d8c34098/lib/lex_credo/check/warning/use_start_supervised.ex) | Prefer supervision tied to the test lifetime. |
| [`NoEnumAllAssert`](https://github.com/sippy-platform/lex_credo/blob/233875da1c66f5623593bdc69a27f2a0d8c34098/lib/lex_credo/check/warning/no_enum_all_assert.ex) | Identify aggregate assertions that hide which element failed. |
| [`NonBooleanWithStrictOperator`](https://github.com/sippy-platform/lex_credo/blob/233875da1c66f5623593bdc69a27f2a0d8c34098/lib/lex_credo/check/warning/non_boolean_with_strict_operator.ex) | Review non-boolean literals in strict boolean expressions. |

## [credo_contrib 0.4.0](https://hex.pm/packages/credo_contrib/0.4.0)

[Source](https://github.com/xtian/credo_contrib/tree/ee656002f17bff1fcabcf0e54f843cdc272dc185) by Christian Wesselhoeft. © Christian Wesselhoeft. [ISC](https://github.com/xtian/credo_contrib/blob/ee656002f17bff1fcabcf0e54f843cdc272dc185/LICENSE.md).
[Plumbline selection](../lib/plumbline/plugins/credo_contrib.ex)

| Rule | What to review |
| --- | --- |
| [`EmptyDocString`](https://github.com/xtian/credo_contrib/blob/ee656002f17bff1fcabcf0e54f843cdc272dc185/lib/check/empty_doc_string.ex) | Catch empty documentation strings that inflate documentation coverage. |
| [`WithBareVariableMatch`](https://github.com/xtian/credo_contrib/blob/ee656002f17bff1fcabcf0e54f843cdc272dc185/lib/check/with_bare_variable_match.ex) | Find a bare variable on the left of `<-` in `with`. It matches every value. |
| [`PublicPrivateFunctionName`](https://github.com/xtian/credo_contrib/blob/ee656002f17bff1fcabcf0e54f843cdc272dc185/lib/check/public_private_function_name.ex) | Flag names shared by private and public functions of different arities. |

## [credo_naming 2.1.0](https://hex.pm/packages/credo_naming/2.1.0)

[Source](https://github.com/mirego/credo_naming/tree/60ddab0e359b6986d9e6b959892872ce3dd1b07f) by Mirego and Rémi Prévost. © 2019 Mirego. [BSD-3-Clause](https://github.com/mirego/credo_naming/blob/60ddab0e359b6986d9e6b959892872ce3dd1b07f/LICENSE.md).
[Plumbline selection](../lib/plumbline/plugins/credo_naming.ex)

| Rule | What to review |
| --- | --- |
| [`ModuleFilename`](https://github.com/mirego/credo_naming/blob/60ddab0e359b6986d9e6b959892872ce3dd1b07f/lib/credo_naming/check/consistency/module_filename.ex) | Check that the path of a single-module file follows the module name. Review projects with custom acronym conventions. |

## Other checks reviewed

- [Oeditus ChangeRiskAntiPatterns](https://github.com/Oeditus/oeditus_credo/blob/c39d3575bcfe65921d7322bd3598ee04c5986403/lib/credo/check/refactoring/change_risk_anti_patterns.ex) needs coverage data from a prior test run. Keep it separate until CI supplies that data.
- [ExSlop](https://github.com/elixir-vibe/ex_slop/tree/10f508ecc3b84b3e7dfbc8daa6d7e9b64a24ce04) also checks database queries. Those checks suit Ecto applications. The selection here targets packages with no database requirement.
- [ForbiddenPrefixes](https://github.com/wkirschbaum/credo-claude-checks/blob/f19c7271346afb6723120df80c3f72acac011488/lib/claude_checks/check/forbidden_prefixes.ex) by Wilhelm Kirschbaum, © 2026 Wilhelm Kirschbaum, [MIT](https://github.com/wkirschbaum/credo-claude-checks/blob/f19c7271346afb6723120df80c3f72acac011488/LICENSE). A ban on `do_` or `normalize_` can flag legitimate helpers and existing public names.
