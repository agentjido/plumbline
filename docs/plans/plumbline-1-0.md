# Plumbline 1.0

**Goal** — Give a program one way to check facts against a standard, explain
each gap and verify a permitted repair. Use the same evaluator for an Elixir
project, a GitHub repository and an HTTP service.

**Historical design trial, 2026-12-22.** This record describes an earlier
prototype based on `4412581`. Its examples, command names, paths and test
counts refer to that prototype. For the current rewrite, see the
[implementation](../../lib/plumbline.ex), [assessment flow](../reference/assessment.md)
and [migration guide](../../guides/overview.md#migrate-from-the-09-project-api).
The published 0.9 package does not include this API.

## The whole assessment API

Run this example in IEx with the library on the code path. It needs no Mix
project, application startup, configuration, database or server.

```elixir
alias Plumbline.{Assessment, Check, Standard}

standard =
  Standard.new!("production", [
    Check.new!("available", "status", equals: 200),
    Check.new!("limit", "latency_ms", max: 500),
    Check.new!("goal", "latency_ms", max: 250, required: false)
  ])

facts = %{"status" => 200, "latency_ms" => 320}
assessment = Plumbline.assess(standard, facts)

%Assessment{results: [_, _, _]} = assessment
true = Assessment.passed?(assessment)
false = Assessment.met?(assessment)

[%{id: "production.goal", status: :drift, gap: 70}] =
  assessment |> Assessment.climb(limit: 5)
```

| Function | Contract |
| --- | --- |
| `Check.new!(id, fact, opts)` | Return a check. Accept one comparison, a required flag (default true), severity, unit and optional repair prerequisites. Reject invalid definitions before observation. |
| `Standard.new!(id, members)` | Return an ordered standard. Members are checks or reusable standards. Expand nested names once. Reject duplicate paths, unknown prerequisites and cycles. |
| `Plumbline.assess(standard, facts, opts \\ [])` | Return an immutable assessment with one result per check, in declaration order. Supply time, evidence metadata, collection errors and dated exceptions explicitly when needed. |
| `Assessment.passed?(assessment)` | Return true when all required checks pass or have an applicable exception. |
| `Assessment.met?(assessment)` | Return true only when every check is met. Use this for strict verification. |
| `Assessment.climb(assessment, opts \\ [])` | Return the unresolved results. Order requirements, targets and improvement checks by class, then severity and stable ID. Apply the optional positive limit last. |

Compose standards with ordinary lists. A reusable `actions` standard inside
`jido` gives the ID `jido.actions.default_token`. Preserve these IDs across
data formats. Resolve imports, versions and permitted overrides before
construction. One fact can support many checks.

Use string IDs and fact keys. Reserve dots for ID paths. The constructors
raise `ArgumentError` on invalid definitions. Drift is a valid result.
Use `assessment.results` for all rows and `Assessment.climb/1` for all gaps.
The CLI applies its own display limit.

For example, with the same standard, a dated exception can permit a
530 ms observation in CI. Both gaps remain visible. A missing reading
still blocks CI.

```elixir
opts = [
  at: ~U[2026-12-22 12:00:00Z],
  exceptions: %{
    "production.limit" => %{reason: "Service migration", expires: ~D[2026-12-22]}
  }
]

slow = Plumbline.assess(standard, %{facts | "latency_ms" => 530}, opts)
true = Assessment.passed?(slow)
false = Assessment.met?(slow)
[%{gap: 30}, %{gap: 280}] = Assessment.climb(slow)

missing = Plumbline.assess(standard, Map.delete(facts, "latency_ms"), opts)
false = Assessment.passed?(missing)
```

## Rules that must survive the cuts

- Use `equals`, inclusive `min` and/or `max`, or strict improvement over
  `previous` with `direction: :minimize` or `:maximize`. Keep the comparison
  separate from the required flag. Severity orders advice only.
- Accept a scalar or a sample such as `%{actual: 320, previous: 400}`.
  Compare before rounding. Keep false and zero. Reject invalid confidence,
  missing history and wrong types as unknown. Never dispatch through an
  untrusted sample struct. No clock, file, network or Mix access in evaluation.
- Preserve ID, source, actual value, expectation, status, reason, gap,
  previous value, trend, unit, severity, confidence and exception when present.
  Retain evidence identity, completeness, case IDs and findings for comparison.
  A missing proof and a failed proof can have the same count.
- A measured mismatch is `:drift`. Missing or stale evidence is `:unknown`.
  Record a collection failure once in `assessment.errors` and identify affected
  checks. Keep history separate. A timeout must never reuse a past pass.
- A dated exception names one required check. Supply the evaluation date
  with `at:` and reject a missing date when time affects the verdict. An
  exception permits known drift through its last UTC date. It cannot excuse
  unknown evidence, remove a gap, change strict verification or grant a write.

## Keep effects outside the evaluator

A trusted source (`lib/plumbline/plugin/source.ex`) returns
`{facts, opts}` for `Plumbline.assess/3`. The [HTTP plugin](../../lib/plumbline/plugins/http.ex)
uses Req once for all selected fields. The host supplies the endpoint and
credentials. [Compose readings](../../guides/sources.md#combine-readings)
with `Source.combine/2`. It preserves errors and evidence for each selected
fact. The [Mix plugin contract](../../lib/plumbline/plugin.ex) handles commands.

Keep an executable plan separate from the assessment. Introduce a public
repair module only after two integrations need the same contract. A plan
binds the subject ID, policy IDs, observed values, proposed values and
prerequisites. Two GitHub Actions checks can share one write. A saved report
can explain the change. Only an authorized host can apply a reviewed plan.

Recheck identity and values before each write. A changed plan is a conflict.
Block writes on unknown evidence or unmet prerequisites. Verify by reading
again. Retry reads only. Report completed operations and stop on conflict,
failure or unverified state. A second run after success must plan zero writes.
CI never applies a plan.

## What changed

Every production function must support a named check, preserve evidence,
explain a decision, verify an authorized repair or serve a documented caller.
Delete the rest. Remove the superseded path in the same change that migrates
its last caller. Record deleted code separately from moved or added code.

| Target | Decision and proof |
| --- | --- |
| [Root API](../../lib/plumbline.ex) | Removed eight project entry points. The Mix tasks use [Runner](../../lib/plumbline/runner.ex), Report and Lock directly. Fresh and saved runs share the same contract reads. |
| [Standard](../../lib/plumbline/standard.ex) | Removed `Standard.Step`. The standard holds an ID and checks. Tune.Project (`lib/plumbline/tune/project.ex`) maps metrics to checks and preserves required case IDs. Behavior and mutation read the proof scope directly. |
| Project rules (`lib/plumbline/standards.ex`) | Ladder and Tune send checks to `Plumbline.assess`. Removed five built-in gap callbacks. The engine tests (`test/plumbline/engine_boundary_test.exs`) guard the single comparison path. |
| Report (`lib/plumbline/report.ex`) | Text and JSON use one ranked list. A lock proposal never takes a repair slot. |
| Saved Covenant matrices (`test/plumbline/mutation/reports_test.exs`) | Removed the reader for reports without a verified revision. Kept the native challenge, proof identities and license. |
| GitHub profile (`lib/plumbline/plugins/git_hub/profile.ex`) | Import decoded groups at the edge. The GitHub source (`lib/plumbline/plugins/git_hub.ex`) reads selected settings through HTTP or a host reader. |
| [Mutation plugin](../../lib/plumbline/plugins/mutation.ex) | Package the worker with the advisory reader. Use the same assessment for the challenge verdict and climb. Expose only complete and current results as facts. |
| Infrastructure | Exclude a native watcher, registry, database, scheduler, second policy language, package split and mandatory YAML parser. Use ordinary functions before adding a DSL or another behaviour. |

Do not move Mix, quality tools, mutation campaigns or GitHub details into
the evaluator. Keep the existing protected ladder, API and behavior checks,
Tune comparisons and useful Mix commands in the Elixir integration. A lower
line count never justifies lost evidence or weaker protection.

## Path to a release candidate

Work in place. For each item record the revision, check results, code removed
and next unresolved condition here. Use local fixtures and simulated writes.
For every new export or dependency, name the caller that needs it. Delete
unused paths, their configuration and their documentation together. A move,
rename or new wrapper counts as zero deletions.

- [x] **0. Establish the baseline.** At `4412581`, tracked `lib/` has 83 Elixir
  files and 10,170 lines. Mutation tooling accounts for 2,480 lines.
  Local CI exited 0. Measured Type checked at 96.53% coverage. Protection
  requires Type checked, 96% coverage, API and Behavior. All 378 regular
  tests, three API tests and nine scenarios passed. No gap. No code removed.
  The [comparison proposal](https://github.com/agentjido/plumbline/pull/13) at
  `4da7319` supplies scalar comparison. The offline trial used Keeper's loader.
  It matched 162 results on ID, status, gap and reason, plus nine CI decisions
  and climb orders. The trial covered three GitHub snapshots, three example
  projects and three exception cases. This is reference evidence only.
- [x] **1. Prove the small API.** The boundary test (`test/plumbline/engine_boundary_test.exs`)
  runs five compiled modules in an empty directory without Mix or application
  startup. [Measurements](../../test/plumbline/measurement_test.exs) cover
  zero, false, precision, invalid samples and missing history. The assessment
  tests cover dated evidence, errors, ordering and invalid prerequisites.
- [x] **2. Reproduce Keeper.** The saved inputs (`test/support/keeper/replay_helper.exs`)
  and [replay](../../test/plumbline/assessment_test.exs) match all 138 GitHub
  rows, including actions, prerequisites, verdicts and climb order. Both
  original GitHub YAML profiles also passed with an external decoder and no
  Keeper module loaded. [Portable cases](../../test/plumbline/portable_test.exs)
  cover 24 rows in three examples and three exception cases. The old editor
  action becomes a plan suggestion. No assessment grants a write.
- [x] **3. Migrate Plumbline.** The ladder (`test/plumbline/ladder_test.exs`),
  Tune (`test/plumbline/tune_test.exs`) and behavior (`test/plumbline/standard.exs`)
  tests cover skipped and failed proofs, changed IDs at equal totals and
  incomparable baselines. Compared 16 old and new Tune objectives across
  1,728 samples. All verdicts and evidence matched. Of these, 1,704 rows
  matched exactly. In 24 rows the displayed gap changed by less than
  10⁻¹² because of rounding after comparison. Refresh old Tune baselines.
- [x] **4. Prove repair and portability.** Simulated GitHub writes (`test/plumbline/plugins/git_hub/repair_test.exs`)
  covered 13 settings in 11 groups over two passes. The repeat run made no
  writes. Failure cases (`test/plumbline/git_hub/repair_safety_test.exs`)
  include a changed subject, malformed evidence, lost acknowledgement and
  partial success. A loopback HTTP test (`test/plumbline/http_test.exs`)
  used one reading for two checks, rejected stale approval, verified the
  correction and blocked both checks after disconnection.
- [x] **5. Verify the candidate.** The local package passed the isolated
  consumer and all checks below. No live provider calls or repairs ran.
- [x] **6. Ship the sources together.** The source contract (`lib/plumbline/plugin/source.ex`)
  lets a host combine HTTP, GitHub and verified mutation readings. The
  HTTP tests (`test/plumbline/plugins/http_test.exs`) cover timeouts,
  response limits, HTTP status and missing data. The [GitHub tests](../../test/plumbline/plugins/git_hub_test.exs)
  use three GETs for ten checks. The mutation tests (`test/plumbline/mutation/strength_test.exs`)
  reject stale or partial proof credit.

## Check the built-in sources

The 435-test suite passed on the local candidate. `mix plumbline.ci` exited
0 with a separate copy of the existing local lock. All 13 checks passed,
including six API contracts and nine behavior scenarios. The project
measured Type checked at 96.64% coverage. The lock still protects Type
checked, 96% coverage, API and Behavior. The preview proposed no change.
Package rules and ExDoc passed. The local lock still differs from the
one on the remote base as described in [Local lock migration](#local-lock-migration).

The local package ran in a separate consumer. Req started on the first
HTTP read. All four [source examples](../../guides/sources.md) ran against
local responses. Two proofs detected all five changes to the consumer's
boundary condition. The worker restored the original code. No change
timed out or failed to compile.

The worker moved from `Plumbline.Mutation` to `Plumbline.Plugins.Mutation`.
Use the same `mix plumbline.challenge` command. A full local run on
`plumbline.proofs.I1` tested 371 changes against four proofs. They detected
24 changes. Another 328 survived and 19 failed to compile. None timed out.
The challenge exited 1. Climb reported one advisory. CI still passed.
The combined assessment with GitHub had ten passes and one advisory gap.

Of the 328 survivors, 242 were in functions the proofs never called.
The first suggestion, `m022`, removed API discovery (`lib/plumbline/plugins/practice.ex`).
The terminal test (`test/plumbline/terminal_test.exs`) detected it when
run as a separate control. The full report stayed intact. Use the following
commands to check the same distinction on this revision.

```sh
mix plumbline.challenge plumbline.proofs.I1
mix plumbline.climb --agent --limit 1
mix plumbline.challenge plumbline.proofs.I1 --only m022 --control test/plumbline/terminal_test.exs
```

Both challenge commands report unresolved findings. A control helps to
review the scope of the original proof. It earns no credit for that proof.

On 2026-12-22, the GitHub CLI read [Plumbline at `84142ca`](https://github.com/agentjido/plumbline/commit/84142cab9e00718c52194751f37bec0ecb28fa93).
Replaying the repository, branch and workflow responses over loopback
through Req matched all nine facts shared with Keeper. The extra branch
check confirmed protection. Keeper supplied the other 37 facts. All 46
results matched and passed. The three saved profiles still matched 138 rows.

In Tune, the host supplied a GitHub CLI reader to the same plugin. The 19
local checks and eight local assertions passed at 93.78% coverage. Five of
12 GitHub checks passed on [Tune at `c00a566`](https://github.com/agentjido/tune/commit/c00a56614973da7bc8c64a192f40c65f6e0f02ed).
The branch lacked protection, a pull request requirement, force push and
deletion blocks, and enforcement for the three successful jobs. The
combined policy exited 1. The observation changed no settings.

## Check the shared evaluator

The project tests (`test/plumbline/ladder_test.exs`) cover missing and
duplicate commands, incomplete observations, failing tests with a zero exit
and external plugin settings. The CI task, saved reports and the terminal
use the assessment. The lock and public assessment API stayed unchanged.

The local comparison on `4412581` covered 8,280 project inputs using the
working tree before and after consolidation. The decisions, levels and
suggestions matched. The 1,728 Tune samples retained the results described
in step 3. The three saved Keeper snapshots matched all 138 rows. An
isolated copy of Tune passed the 30 policy and example tests, its quality
checks and all eight local policy checks at 93.72% coverage.

After consolidation, `mix plumbline.ci` returned 0. The coverage run passed
414 tests. The separate API check passed all six contracts. All nine
behavior scenarios passed. The project measured Type checked at 96.78%.
The lock protects Type checked, 96% coverage, API and Behavior. Climb
reported no repairs. The lock preview proposed no change. Mutation proof
strength remains unverified or unmeasured.

The offline package build and isolated consumer passed. Doctor emitted
two warnings in its own code. All four packaged and plan examples ran
in plain Elixir. The [service example](../reference/assessment.md#one-evaluation-path)
ran with only the five core modules. Package rules and ExDoc passed.

## Local checks before consolidation on 2026-12-22

| Check | Exit | Evidence |
| --- | ---: | --- |
| `mix test` | 0 | 413 passed. |
| `mix plumbline.ci` | 0 | Passed without a lock, then with an independent copy of the rebuilt lock. Coverage ran 407 tests. The separate API check passed six contracts. All 22 plugin checks and nine behavior scenarios passed. |
| `mix plumbline --report` | 0 | Measured Type checked at 96.74%. Protected Type checked, 96% coverage, API and Behavior. No first gap. |
| `mix plumbline.climb --agent --limit 1` and `mix plumbline.lock` | 0 | No repairs. No stronger proposal. The on-demand mutation checks have no fresh proof strength results. |
| `mix plumbline.package_rules` and `mix docs --warnings-as-errors` | 0 | Package rules and ExDoc passed. Checked local links in eight changed pages. |
| `mix hex.build` and isolated consumer | 0 | Built locally, unpacked into a temporary path dependency, compiled offline and checked discovery plus 46 unknowns for empty facts. All four examples ran in plain Elixir. Doctor emitted two dependency warnings during the clean build. |

## Saved Keeper results

| Historical profile | Met | Drift | Unknown | CI |
| --- | ---: | ---: | ---: | --- |
| Plumbline before repairs, `ffde230` | 26 | 20 | 0 | Fail |
| Plumbline after repairs, `4412581` | 46 | 0 | 0 | Pass |
| Jido, `91ab956`, using the Plumbline profile | 14 | 27 | 5 | Fail |

The Jido snapshot produced nine plan candidates, 15 reviews and eight
blocked actions. Its profile used Plumbline job names. These results
describe the saved snapshot only.

## Replay Jido offline

After `mix test`, run this command from the package root. It reads the
saved facts and prints the status counts, possible actions and first five
gaps. It needs no GitHub token, Keeper installation or running Mix project.

```sh
elixir -pa _build/test/lib/plumbline/ebin -r test/support/keeper/replay_helper.exs -e '
  snapshot = Enum.find(Support.Keeper.ReplayHelper.cases(), &(&1.name == "jido"))
  result = Plumbline.assess(Plumbline.Plugins.GitHub.standard("jido"), snapshot.facts)
  IO.inspect(Enum.frequencies_by(result.results, & &1.status))
  IO.inspect(Enum.frequencies_by(result.results, & &1.action))
  IO.inspect(Enum.map(Plumbline.Assessment.climb(result, limit: 5), & &1.id))
'
```

The first two entries are `jido.actions.default_token` and
`jido.actions.pr_approval`. They share one GitHub Actions operation.
Use `mix test test/plumbline/git_hub` to see the simulated repair checks.

## Size and scope

With the built-in sources, `lib/` has 92 files and 11,380 lines. The
five core files remain byte-for-byte identical at 399 lines. The net
increase of 432 lines includes 59 for the source contract, 178 for HTTP
and 122 for GitHub. Mutation moved into the plugin directory and grew
by 75 lines. Other integration changes removed two lines net. Req is now
a direct dependency of the HTTP plugin. The dependency lock did not change.

After consolidation and before the source plugins, `lib/` had 89 `.ex` files.
Consolidation changed
10,841 lines to 10,948 lines. The diff against the previous local candidate
has 370 additions and 263 deletions. The five core modules stayed at 399
lines. The largest increase was in the translation of project observations
to checks and the grouping of results. That step added no dependencies.

| Responsibility | Files | Lines | Change |
| --- | ---: | ---: | ---: |
| Core assessment | 5 | 399 | 0 |
| Standards and Ladder | 2 | 396 | +114 |
| Project discovery, execution and evidence | 12 | 1,162 | +16 |
| Check plugins and local Credo rule | 19 | 2,430 | −39 |
| Lock, API and behavior contracts | 10 | 1,371 | 0 |
| Reports, repair guidance and terminal output | 5 | 745 | −8 |
| Mix tasks | 14 | 899 | +1 |
| Tune | 3 | 636 | +23 |
| GitHub checks and repair | 3 | 471 | 0 |
| Mutation testing | 16 | 2,439 | 0 |

The following table records cuts made before consolidation.

| Code removed from the baseline | Lines cut |
| --- | ---: |
| Root climb, review and command helpers | 40 |
| Standalone Plan preview and Catalog baseline | 15 |
| Step struct and duplicate scalar gap clauses | 19 |
| Covenant matrix reader and obsolete report fallback | 51 |
| Duplicate mutation operator branches | 23 |
| **Conservative total** | **148** |

The count includes source comments and spacing. For rewritten reports and
operators it counts the net reduction. It gives no deletion credit for
moving project discovery, Tune proof logic or the saved report into other
modules. A comparison during the operator refactor found the same 26,553
mutation sites across the 158 source and test files inspected.

## Local lock migration

Mike authorized a clean refactor and a local lock rebuild. Removed the
old lock, ran all enabled checks, reviewed the proposal and ran
`mix plumbline.lock --write`. The rebuilt lock (`test/plumbline/standard.lock`)
matches that proposal. It keeps the Type checked standard, 96% floor,
13 checks and all three obligation IDs. It also protects the existing
proof feature (`test/contracts/features/proofs.feature`).

The root contract (`test/plumbline/api/plumbline_test.exs`) now protects
only `assess/2,3`. The API command includes six files. The behavior digest
changed because the declaration boundary and its proof now call Tune.Project.
The obligation text and nine scenario IDs remain intact.

An independent copy of the original lock rejects the new hashes. The
[GitHub workflow](../../.github/workflows/ci.yml) reads that baseline from
the base revision. A maintainer must reconcile the approved baseline before
the change can pass that gate. This local migration leaves the workflow
and its comparison rules intact. Publication and release need separate approval.
