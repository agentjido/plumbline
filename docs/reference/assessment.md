---
title: How Plumbline assesses a change
status: current
last-reviewed: 2026-12-23
---

# How Plumbline assesses a change

Follow a check from [configuration](../../.plumbline.exs) to the
[reported gaps](../../README.md#inspect-the-gaps).

## One evaluation path

```text
Standard + facts + evidence → Plumbline.assess → Assessment
```

A host collects facts. Each check defines an expectation. Use
`Plumbline.passed?/1` for the required checks, `Plumbline.met?/1` for all
checks and `Plumbline.climb/1` to inspect the gaps.

```elixir
alias Plumbline.{Check, Standard}

standard = Standard.new!("service", [
  Check.new!("healthy", "status", equals: 200),
  Check.new!("latency", "ms", max: 250, required: false)
])

assessment = Plumbline.assess(standard, %{"status" => 200, "ms" => 320})
true = Plumbline.passed?(assessment)
false = Plumbline.met?(assessment)
[%{id: "service.latency", gap: 70}] = Plumbline.climb(assessment)
```

## Trace a supplied fact

The [standard](../../lib/plumbline/standard.ex) assigns a stable path to each
[check](../../lib/plumbline/check.ex). [Plumbline.assess](../../lib/plumbline.ex)
checks the evidence and calls the [comparison function](../../lib/plumbline/measurement.ex).
The [assessment](../../lib/plumbline/assessment.ex) contains every result and
collection error. The verdict and ordered gaps use those same results.

To add an integration, implement [a plugin](../../lib/plumbline/plugin.ex)
and return `{facts, opts}`. Pass both to `assess/3`. The host chooses
the subject, time and credentials. See the
[plugin guide](../../guides/sources.md#combine-readings) for examples.

## Trace a CI result

| Stage | Responsibility |
| --- | --- |
| Select | [Config](../../lib/plumbline/config.ex) expands ordered declarations and adds omitted prerequisites. [Standard](../../lib/plumbline/standard.ex) rejects invalid ordering. |
| Collect | [Project](../../lib/plumbline/project.ex) binds each fact to one producer. [Runner](../../lib/plumbline/runner.ex) executes commands in order. Observers can supply several facts from one read. |
| Assess | [Result](../../lib/plumbline/result.ex) evaluates each check. [Assessment](../../lib/plumbline/assessment.ex) keeps all results and orders actionable gaps. |
| Explain | [Recommendation](../../lib/plumbline/recommendation.ex) deduplicates actions before applying the limit. It adds verification arguments and an agent prompt. |
| Report | [The Mix task](../../lib/mix/tasks/plumbline.ex) prints the assessment and exits according to `Assessment.passed?/1`. [Climb](../../lib/mix/tasks/plumbline/climb.ex) is informational. |

## Verify an observation

For example, one test run measures coverage of 92%. With the
[Jido standard](../../lib/plumbline/standards/jido.ex), the 90% requirement
passes and the 95% goal stays visible. A failed test command blocks its
dependent checks. Run `mix plumbline --only coverage` to verify a repair.

[Evidence](../../lib/plumbline/evidence.ex) saves full assessments under
the Mix manifest directory. Focused checks leave that report intact.
Climb reuses matching local evidence and collects fresh remote observations.
See the [cache tests](../../test/plumbline/evidence_test.exs) and
[shared test cases](../../test/plumbline/plugins/test_suite_test.exs).
