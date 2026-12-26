# Plumbline documentation

Start with [Getting started](../guides/getting-started.md) to install
Plumbline and read your first report. The [guide overview](../guides/overview.md)
is the entry point for the published documentation.

## Use Plumbline

| I want to… | Read |
| --- | --- |
| Check an HTTP endpoint or GitHub settings and reuse mutation evidence | [Use built-in sources](../guides/sources.md) |
| Update scripts that use retired tasks | [Migrate 0.9 Mix commands](../guides/tune.md) |
| Check public declarations and required behavior | [Protect APIs and behavior](../guides/contracts.md) |
| Decide which checks block a change | [Enforce a standard in CI](../guides/ci-and-locks.md) |
| Look up a command or change a setting | [Commands](../README.md#current-command-reference) and [configuration](../README.md#override-defaults) |

## Change Plumbline

Read the [contributor instructions](../AGENTS.md) before you change a check.

- [Plumbline 1.0](plans/plumbline-1-0.md) records the earlier design trial and its verification results.
- [How Plumbline assesses a change](reference/assessment.md) shows how to add a source
  of facts and trace the same evaluation path through CI and climb.
- [Release Plumbline](reference/releasing.md) covers the release pull
  request, the checks on the merged commit and approval for publication.
- [Choose checks for a project](quality-ladder.md) records the Jido standard and the earlier design proposals.
- [Credo checks](credo.md) lists the rules, their sources and licenses.
  See [Add a local rule](credo.md#add-a-local-rule) for the test procedure.
- [Contract verification in 0.7.0](plans/own-contract-verification.md) gives
  the acceptance criteria for replacing the Covenant integration.
- [LLMDB mutation parity](lessons/llmdb-mutation-parity.md) shows how to
  repeat the comparison of all 591 changes and their test results.
- [Reuse of evidence for focused checks](lessons/focused-evidence-reuse.md)
  measures prerequisite reuse and lists the inputs that invalidate climb.
- [Write a plugin](../README.md#add-a-project-plugin) explains how to add a project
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
