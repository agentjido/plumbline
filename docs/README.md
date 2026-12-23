# Plumbline documentation

Start with [Getting started](../guides/getting-started.md) to install
Plumbline and read your first report. The [guide overview](../guides/overview.md)
is the entry point for the published documentation.

## Use Plumbline

| I want to… | Read |
| --- | --- |
| Compare a change with a baseline | [Measure changes with Tune](../guides/tune.md) |
| Check public declarations and required behavior | [Protect APIs and behavior](../guides/contracts.md) |
| Decide which checks block a change | [Enforce a standard in CI](../guides/ci-and-locks.md) |
| Look up a command or change a setting | [Commands](../README.md#current-command-reference) and [configuration](../README.md#override-defaults) |

## Change Plumbline

Read the [contributor instructions](../AGENTS.md) before you change a check.

- [Plumbline 1.0](plans/plumbline-1-0.md) records the assessment API,
  the cuts, the verification results and the lock migration.
- [How Plumbline assesses a change](reference/assessment.md) traces a result
  from the project settings to the CI verdict and the Tune comparison.
- [Release Plumbline](reference/releasing.md) covers the release pull
  request, the checks on the merged commit and approval for publication.
- [Climbing the quality ladder](quality-ladder.md) lists the standards,
  independent checks and proposed checks. Start here to add a check.
- [Credo checks](credo.md) lists the rules, their sources and licenses.
  See [Add a local rule](credo.md#add-a-local-rule) for the test procedure.
- [Contract verification in 0.7.0](plans/own-contract-verification.md) gives
  the acceptance criteria for replacing the Covenant integration.
- [LLMDB mutation parity](lessons/llmdb-mutation-parity.md) shows how to
  repeat the comparison of all 591 changes and their test results.
- [Write a plugin](../README.md#write-a-plugin) explains how to add a project
  check. See the [project license](../LICENSE) for reuse terms.

## Maintain these pages

Use the [documentation workflow](AGENTS.md), [project role](ROLE.md)
and [intake log](inbox/README.md). The [Mix project](../mix.exs) sets the
paths for the public guides and the two packaged references.

## Historical documents

These records preserve earlier proposals and implementation notes.
Use the guides above for current commands.

- [Proposed interface](archive/design-draft.md) records early command designs.
- [Simplification plan](archive/plumbline-simplification.md) records the
  earlier module layout and migration steps.
- [Plumbline plan](archive/plumbline-plan.md) describes the proposed LLMDB
  experiment and ways to measure whether tests detect defects.
