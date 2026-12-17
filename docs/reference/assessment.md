---
title: How Plumbline assesses a change
status: current
last-reviewed: 2026-12-17
---

# How Plumbline assesses a change

Use this page to trace a result to the code that produced it. Start with
the [report](../../README.md#inspect-the-gaps). Read **Measured** to see the
highest standard the project met. Read **Protected** to see what the lock
requires. Check the CI verdict separately. An API failure can block CI even
when the project meets every level of the quality ladder.

## Trace a CI result

| Question | Where to look |
| --- | --- |
| Why did a check run? | [Plan](../../lib/plumbline/plan.ex) reads the project settings and overrides. It uses the [catalog](../../lib/plumbline/catalog.ex) and available plugins to select checks. |
| What ran and what did it return? | [Runner](../../lib/plumbline/runner.ex) runs the selected checks. [Executor](../../lib/plumbline/executor.ex) records each command result. [Evidence](../../lib/plumbline/evidence.ex) checks the inputs before Runner saves the results. |
| Why did CI fail? | [Ladder](../../lib/plumbline/ladder.ex) uses the [ordered standards](../../lib/plumbline/standards.ex), [lock](../../lib/plumbline/lock.ex) and contract results to separate failures from advisories. |
| Why did the report suggest this repair? | [Report](../../lib/plumbline/report.ex) uses [Repairs](../../lib/plumbline/repairs.ex) to explain the verdict and order the suggested actions. |

Use `mix plumbline --report` to read the last matching results.
If inputs changed, run `mix plumbline.ci` for a fresh result. The
[ladder tests](../../test/plumbline/ladder_test.exs) check that changes
to repair text cannot change the verdict.

## Trace a Tune comparison

[Standard](../../lib/plumbline/standard.ex) turns the plan into objectives.
[Tune](../../lib/plumbline/tune.ex) measures them. When you supply a baseline
with `--against`, [Comparison](../../lib/plumbline/tune/comparison.ex)
checks each objective before it calculates a difference.

For example, the [behavior tests](../../test/plumbline/behavior/standard_test.exs)
include a case called `equal_totals`. One lookup passes in each run.

| Case | Baseline | After the change |
| --- | --- | --- |
| `lookup.I1/map` | Pass | Fail |
| `lookup.I1/struct` | Fail | Pass |

The count stays the same, so `delta` is zero. The preservation check fails
and lists `lookup.I1/map` as a regression. Read `cases.transitions` to see
both changes. A null delta means the comparison could not establish a
difference. See [Measure changes with Tune](../../guides/tune.md) for the
commands and [Protect APIs and behavior](../../guides/contracts.md) for
the evidence each case needs.
