---
title: Plumbline plan
status: historical
last-reviewed: 2026-12-17
source: docs/plumbline-plan.md
---

# Plumbline plan

> **Archived plan.** Use the [guides](../../guides/overview.md) for current instructions.
> The LLMDB experiment and the remaining decisions are proposals.

Plumbline defines what the project must preserve. An agent chooses the edits. A maintainer approves changes to the promises and the checks that protect them.

## One standard, three questions

| Dimension | Question | Evidence |
| --- | --- | --- |
| Implementation | How well is the code built? | Compiler results, strict Credo findings, line coverage, Doctor, Dialyzer |
| Specification | What must the component do? | A stable obligation ID, boundary, expected outcomes and named cases |
| Conformance | Does this implementation keep the promise? | Public API contracts and passing proofs bound to each obligation |

An ambiguous requirement needs a maintainer decision. A missing declaration is a specification gap. An absent or skipped proof leaves conformance unverified. A failed assertion is a violation. A passing example is evidence for that example only.

Measure detection strength separately under conformance. A test can pass on the correct implementation and also pass when a known defect returns.

## What runs today

[Standards](../../lib/plumbline/standards.ex) defines the built-in order. [Plan](../../lib/plumbline/plan.ex) resolves the project settings and active plugins. [Standard](../../lib/plumbline/standard.ex) turns that plan into measurable objectives. The CLI, CI and Tune use the same checks, settings and [policy gaps](../../lib/plumbline/ladder.ex). Use plain Elixir structs and functions. Keep the policy in Plumbline and project overrides in `.plumbline.exs`.

| Through | Added checks |
| --- | --- |
| Build | Compile without warnings, format, unused dependencies when applicable, zero compile cycles |
| Readable | Strict host Credo and enabled Plumbline rules |
| Tested | Passing coverage suite and the highest applicable coverage floor |
| Documented | Doctor and enabled package and inventory checks |
| Type checked | Dialyzer |

Keep standalone checks at every target. These include enabled API, behavior, examples, performance, Reach and external plugins. One failed check cannot be offset by a higher score elsewhere.

### Agent loop

~~~sh
mix compile
mix plumbline.tune --agent --through readable > /tmp/start.json
mix plumbline.tune --agent --only credo --against /tmp/start.json
mix plumbline.tune --agent > /tmp/candidate.json
mix plumbline.ci
mix plumbline --report
mix plumbline.lock
~~~

1. Start in a clean, isolated checkout. Build generated inputs before measurement. Keep reports outside the measured files.
2. Select the target. A focused run returns one objective. A through run includes the suite and independent checks and reports `target_met`. Both leave `complete` null. Only the full assessment can claim completion.
3. Inspect the gap, failing IDs, findings and evidence. Use `--only tests` to keep the full inventory. The summary omits passing test details. The agent controls strategy, budgets and candidate retention.
4. Compare with an explicit report from the same schema. Delta equals current minus baseline. Coverage changes use percentage points. Inspect new findings and lost cases even when totals improve. Never compare unlike units or infer a baseline from history.
5. Rerun CI before adoption. The measured checkpoint can exceed the approved one. A maintainer reviews any stronger lock separately.

### What must stay fixed

| Agent change | Hold fixed | Valid comparison |
| --- | --- | --- |
| Refactor the implementation | Approved requirements, fixtures, tests, settings | Failures, coverage, individual conformance cases |
| Improve readability in a test helper | Credo policy and tools | Credo findings. The test fixture changed, so test deltas are unavailable. |
| Clarify a requirement | Existing implementation and independent cases | Declaration gaps and explicit review of any changed intent |
| Rewrite a proof | Implementation, requirement, fixture, challenge and expected failure | Detection of the same defect. A changed protected file still requires review. |

[Evidence](../../lib/plumbline/evidence.ex) identifies Mix source roots, project files and declared plugin inputs. CI and Tune discard a run if the inputs or lock change during measurement. Generated reports and the lock stay outside the source snapshot. A changed lock can reclassify a saved run. Unknown inputs cannot support reuse. [Comparison](../../lib/plumbline/tune/comparison.ex) checks each objective separately. Missing evidence gives no credit. Contradictory outcomes on identical inputs are unverified.

### Protection

Version 2 of [the lock](../../lib/plumbline/lock.ex) records the approved checkpoint, coverage floor, API and native behavior digests, each required check and its settings, obligation IDs, and Covenant declarations and proof files. It protects the selected rules even when a command still exits successfully. Added protections can be proposed. Removing or changing an approved entry fails CI. Keep the approved copy outside the candidate checkout and supply it with `PLUMBLINE_BASE_LOCK`.

The lock protects the reviewed artifacts. Review file changes even when the new proof is stronger. Existing version 1 locks retain their original scope until a maintainer adopts a version 2 proposal.

## LLMDB acceptance experiment

Use a disposable LLMDB checkout with the candidate Plumbline dependency. Keep catalog inputs and the external runner fixed. Run the API and behavior suites first.

1. Confirm that editing `maintainer/llm_db/normalize.ex` changes the snapshot. Repeat an unchanged measurement and check the same evidence.
2. Verify that the full Tune report includes coverage, documentation, types and standalone checks. A Readable pass alone cannot earn completion.
3. Preview the stronger lock. In the disposable copy, disable performance and check for a named failure. Restore the setting.
4. For `llmdb.lookup.I1`, change exact lookup to follow an alias in an isolated worker. Confirm the defect independently. The original proof must fail at the expected assertion.
5. Remove only that assertion from the proof in the disposable copy. The clean proof should still pass. Repeat the challenge. Expect `detected` to become `survived`, delta −1. Expect the version 2 lock to identify the changed file.
6. Reject an undeclared obligation, stale report, unmatched test, failed clean run, invalid transformation or unrelated exception. See [the runner contract](../../guides/getting-started.md#review-the-results).

A report from a project runner gives agent feedback. CI must use an independent, trusted runner before it can require detection. A saved report alone cannot establish protection.

## Next decisions

- **Protect defect detection.** Pilot one maintainer-approved defect and obligation pair with a trusted runner. Rerun clean and defective variants in isolation. A survivor fails. An inapplicable challenge needs review. Keep the identity of every approved pair.
- **Measure retention.** Start matched LLMDB histories from one verified revision. Compare existing tools, Plumbline, and Plumbline with approved challenges. Use the same tasks, model and budget. Evaluate each accepted change against independent hidden cases. Track silent regressions per 100 completed changes alongside verified task completion, cost and review time. Calibrate with ten changes per arm before extending the study.
- **Add checks when they answer a concrete question.** Reach can enforce dependency boundaries. ExAST can inspect syntax. Ragex can identify callers for investigation. A missing graph edge cannot establish that removing an API is safe. Reuse the current plugin contract before adding library or Phoenix presets.
- **Strengthen specifications.** Add properties with stated generators, models with explicit transitions, bounded checks with stated limits, or proofs with assumptions and an implementation link. Reconstruct one replaceable component from only its specification and public dependencies. Evaluate the replacement against hidden cases. Investigate differences as possible specification gaps. Success increases confidence within that scope.
