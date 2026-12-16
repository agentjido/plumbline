# Plumbline plan — can the tests still catch the defect?

**Experiment plan and pilot instructions · 16 December 2026**

Plumbline defines an opinionated quality standard in code. The long-term goal is to let a maintainer protect the ability to detect a specific defect, even when an agent rewrites the implementation or the tests.

**Start with LLMDB.** Measure whether better evidence helps agents make safer changes than the tools a maintainer already has. Build the smallest interface that can answer that question. Defer the general framework until the results justify it.

## 1. The first experiment — exact model lookup

**Question.** Can an agent weaken a passing test without losing its name, tag, or passing status? Can we detect the loss of protection?

### What we observed

We used the LLMDB Plumbline worktree with Elixir 1.20.5 and OTP 29 at revision `2a02fe5f57ab4aa1e2b168b8dee9e4cf20e02640`. This worktree contains the Covenant proof. Other LLMDB checkouts can have different tests. The following paths refer to that revision.

1. In `lib/llm_db/packaged_lookup.ex`, change the lookup mode inside `exact_model/3` from `:canonical` to `:alias` in memory. This deliberately introduces one known defect.
2. Run `test/contracts/proofs/lookup_contract_test.exs` against the original and defective implementations. Its fixture gives the model `vendor/model:stable` the alias `short`.
3. Repeat after removing only the following assertion from the in-memory test. Keep the remaining assertions, test name, and `llmdb.lookup.I1` tag.
4. Run each combination twice in fresh Elixir processes with ExUnit seed 0. Use the same compiled test dependencies and local catalog fixtures.

~~~elixir
assert {:error, :not_found} = LLMDB.model(:openai, "short", match: :exact)
~~~

| Proof under test | Original implementation | Defective implementation | Detects the defect? |
| --- | --- | --- | --- |
| Existing proof | Pass | Fails on the exact lookup assertion | Yes |
| Same proof with that assertion removed | Pass | Pass | No |

Both repetitions gave the same outcomes. The original implementation passed either version of the test. The defective implementation incorrectly returned the alias target. **A passing test count of one concealed the loss of protection.** This experiment did not measure coverage or the ability of the entire suite to catch the defect.

### Correct the requirement before protecting it

“Exact lookup rejects aliases” is too broad. The [regional model fixture](../llmdb/test/llm_db/catalog_test.exs#L121) includes a string that serves as both an alias and a canonical ID for the same provider.

**Proposed wording for maintainer review.** Exact lookup must select the row whose canonical ID equals the supplied ID in the selected provider and catalog. If there is no such row, return `{:error, :not_found}`. Never follow an alias in exact mode.

| Input | Ordinary lookup in this fixture | Exact lookup |
| --- | --- | --- |
| `short` exists only as an alias | Return `vendor/model:stable` | Return `{:error, :not_found}` |
| `eu.anthropic.model` is both an alias and a canonical Bedrock ID | Return the regional row | Return the regional row |

We also ran the Bedrock fixture through the public lookup functions in memory. The original returned the regional row with input cost 5.5 for both calls. With the same injected defect, ordinary lookup still returned 5.5, but exact lookup returned the base row with input cost 5. Both repetitions agreed.

These are two cases for **one** defect. They are public calibration cases. Exclude them from the hidden evaluation. The runs establish that a test can lose a useful distinction and that a requirement can omit a critical condition. Whether Plumbline helps agents make better repairs remains open.

## 2. Run the comparison before building the framework

LLMDB already has [Mix quality checks](../llmdb/mix.exs), ExUnit, and [consumer CI](../llmdb/.github/workflows/ci.yml). Keep them. The next assignment is to compare three forms of feedback on the same LLMDB tasks.

| Arm | What the agent can see | Question |
| --- | --- | --- |
| A · Existing tools | Project instructions, source, ordinary Mix commands, tests, and existing CI checks | What can an agent already do? |
| B · Structured evidence | Everything in A plus a compact report of objectives, constraints, findings, and deltas from the same checks | Does organizing the evidence improve repairs or reduce review time? |
| C · Defect detection | Everything in B plus the outcome of known, visible defect challenges by obligation ID | Does evidence about test strength add value beyond B? |

### Protocol

1. **Freeze the tasks.** A maintainer selects ten distinct LLMDB defects with reproducible symptoms and independent acceptance cases. Prefer historical defects. Label synthetic defects separately. Confirm that each hidden case fails on the broken snapshot for the expected reason and passes on the reference repair. If ten valid cases are unavailable, report the smaller pilot without applying the ten-case threshold.
2. **Separate feedback from scoring.** Keep hidden cases, reference repairs, and scoring code outside agent workspaces. The visible challenges in C must differ from the hidden cases. Never disclose which hidden assertions failed during a trial. Hold existing protections constant in all three arms.
3. **Run matched trials.** Start each arm from an identical isolated snapshot per task. Use fresh sessions, the same model and effort, the same repair request, and equal time and compute limits. Set limits before the run. Rotate arm order and include check time in the budget. Log the patch, tool versions, input digests, run costs, and stop reason. The agent chooses its own strategy.
4. **Score independently.** Count a correct repair only if the hidden acceptance cases and existing protections pass and the independent regression suite finds no new defect. Record false passes when visible checks pass but hidden checks fail. Report timeouts and invalid trials separately. Use blinded patch review where possible. Record review minutes and the cost of maintaining challenges.
5. **Compare paired outcomes.** Show wins, losses, and ties for B against A and C against B. Report new regressions, false passes, elapsed time, agent compute, and maintainer effort alongside correct repairs. Keep each measure in its own units.

### Decide what to build

Use the following **proposed pilot criteria**. Agree on them before exposing hidden results. Ten tasks support a follow-up decision, not a general effectiveness claim.

- Advance an arm if it produces at least two more correct repairs out of ten than its comparator, or ties on correct repairs and saves at least 20% of total review time after including setup and maintenance. Require no increase in regressions or false passes.
- If B adds little and C improves on B, compare C directly with A before proceeding. If only B helps, ship the evidence interface and defer routine defect challenges. If C fails to beat A, keep the simplest arm that meets the criteria. If neither helps, keep the useful LLMDB tests and stop the rewrite.
- If C helps, repeat on a different package before making defect challenges a default. If native tools already catch nearly every defect, record the lack of room for improvement. Do not choose easier comparisons after seeing the results.

## 3. Build only what the pilot needs

[Plumbline.Standard.for_project/2](lib/plumbline/standard.ex) builds one versioned struct with an ordered list of step structs. The steps set the targets. The plugins return [observations](lib/plumbline/contract/observation.ex). The evaluator calculates each gap without changing the targets.

| Step | Dimension | Pilot target |
| --- | --- | --- |
| `tests` | Implementation | Zero failures in an executed suite |
| `credo` | Implementation | Zero findings from the resolved host Credo command |
| `obligations` | Specification | Zero declaration issues, including missing required IDs |
| `obligation_tests` | Conformance | Zero obligations without complete passing proofs |
| `defect_detection` | Conformance | Detect `lookup.exact_follows_alias` once in arm C |

The original LLMDB configuration supplies three required IDs. Plumbline checks every declared ID and any extra IDs in the configuration. An empty inventory cannot establish conformance. The declaration check finds structural gaps. It cannot judge whether a requirement states the intended behavior. Refer ambiguous intent to the maintainer.

### Replay the missed cases

All three groups in the historical comparison repaired nine of ten defects. Each missed the outer atom key in experimental metadata. A separate check of one retained repair found that a plain map worked and a validated model raised an exception. These observations motivated four visible regression cases. Keep them out of future hidden scoring.

The package lists [requirements](lib/plumbline/standard/requirement.ex) in `test/plumbline/standard.exs`. Each has a stable ID, public boundary, promise and map of named cases to expected observations. The [ExUnit bindings](README.md#define-required-behavior) live in a separate directory. A proof cannot remove a case by dropping a tag. An approved behavior digest protects the declaration and all files in the behavior and shared fixture directories. An agent can replace implementation code while those files stay fixed. A maintainer reviews changes to intended behavior or approved evidence.

The [lock](README.md#protect-an-improvement) lives beside the declaration in `test/plumbline/standard.lock`. Use `mix plumbline.lock` to preview a proposal from the last matching assessment. Use `mix plumbline.lock --write` to update the file for Git review. CI can compare it with an independent copy from the approved base revision through `PLUMBLINE_BASE_LOCK`. Tune leaves the lock unchanged.

| Example | Broken parent | Saved agent repair | Historical fix |
| --- | --- | --- | --- |
| [Experimental metadata](experiments/behavior_examples/experimental/test/plumbline) | `a039384` failed both assertions | `t07C` failed the outer key and direct versioned Flex policy | `4e8eac8` passed both |
| [Hosted reasoning](experiments/behavior_examples/reasoning/test/plumbline) | `d309507` failed both assertions | `t10C` passed the map case. The struct raised an exception. | `817734c` passed both |

To reproduce a row, copy its example tree into an isolated checkout of the indicated LLMDB revision. Use the local Plumbline dependency and compile in the test environment. Run `mix plumbline.tune --agent --only obligation_tests` and `mix plumbline --only obligations --agent`. The saved repair column used the archived implementation patches on the respective parents. Each check used the same two tests across all three implementations. The focused check exited 1 for both parents and both saved repairs. It exited 0 for both historical fixes. Tune classified the exception as unverified. The replay checks known examples and cannot establish that agents will make fewer errors.

### Run the pilot

Use a disposable copy of the revision in section 1. Point its existing Plumbline dependency at this checkout. Prepare dependencies and compile in the test environment before capturing JSON. Keep the experiment host and reports outside the candidate. Use a fresh report directory per trial.

~~~sh
export MIX_ENV=test HEX_OFFLINE=1
export PLUMBLINE=/absolute/path/to/plumbline
reports=$(mktemp -d)
mix deps.compile plumbline
mix compile

# Arm B
mix plumbline.tune --agent > "$reports/before.json"
mix plumbline.tune --agent --only credo --against "$reports/before.json"

# Arm C
mix run --no-compile --no-start "$PLUMBLINE/experiments/llmdb_lookup.exs" > "$reports/lookup.json"
mix plumbline.tune --agent --challenge "$reports/lookup.json" > "$reports/original.json"

# After a candidate edit, rebuild and repeat the challenge.
mix compile
mix run --no-compile --no-start "$PLUMBLINE/experiments/llmdb_lookup.exs" > "$reports/candidate.json"
mix plumbline.tune --agent --challenge "$reports/candidate.json" \
  --only defect_detection --against "$reports/original.json"
~~~

The [challenge](experiments/llmdb_lookup.exs) starts two fresh Elixir processes. It checks that the clean proof passes and that the mutation changes the result of the alias lookup. It accepts only the expected assertion failure as detection. It expects the one tagged lookup proof at this revision. A changed proof layout, a timeout, or an unrelated failure can make the result unverified. The script changes code only in memory. Its optional `--weaken` flag is a calibration control. Tune rejects this control as candidate evidence.

Use a trusted host to collect the challenge file. Tune checks the snapshot, script, declaration and fixture digests. This identifies the inputs. It cannot authenticate a report written by the candidate. Keep challenge feedback separate from CI and hidden scoring.

### Use the existing checks

- Run Mix and ExUnit in disposable copies. Compile once per isolated input when possible. Distinguish a usable build with a warning from a failed build. A warning can fail the quality target while tests still run. Only a missing execution prerequisite blocks a dependent check.
- Reuse Covenant declarations and `@tag obligation:` bindings. Check actual executions. A missing tag, excluded case, or empty suite cannot establish conformance. Use Covenant's mutation support when it can express the intended defect. A small deterministic substitution is sufficient for the exact-lookup experiment.
- Keep the baseline, patch, and reports in the external harness. Use ordinary data and a pure comparison function. No database, automatic trial recording, general plugin registry, or Tune dependency is necessary for the comparison.

### Measure verification strength separately

| Question | Example evidence |
| --- | --- |
| Implementation quality — how well is the code built? | Strict Credo findings, warnings, coverage |
| Specification quality — is the promise explicit enough to test? | Stable obligation ID, scope, expected outcome, and reviewed edge cases |
| Conformance — does the implementation satisfy the promise? | A fresh, passing test for the approved obligation |
| Verification strength — would that test expose a known violation? | The same test fails for the expected reason on the defective variant |

Report verification strength as a separate measure under conformance during the pilot. Decide later whether it warrants a fourth dimension. A missing specification is a visible gap. Only a maintainer can resolve ambiguous intent. Installing a package cannot supply that intent.

For each challenge, record the stable defect ID, obligation revision, fixture digest, exact transformation, expected failure, and the test that witnessed it. Verify that the transformation applies exactly once and changes the behavior. Run baseline and variant in isolation.

| Result | Rule |
| --- | --- |
| `detected` | The clean proof passes and the challenged proof fails on the expected behavior. |
| `survived` | The defect is confirmed present and the proof still passes. |
| `unverified` | The baseline fails, the mutation no longer applies, no relevant case runs, or the result is ambiguous. Compilation failures, timeouts, and unrelated failures never earn credit. |

**Future protection.** Let a maintainer approve a particular obligation and defect ID pair. CI must then demonstrate detection again. A survivor fails the protection. An inapplicable challenge requires review and cannot pass silently. Preserve individual identities. A new detection elsewhere cannot compensate for a lost one. A maintainer can replace a challenge after a refactor without committing the project to one implementation.

## 4. Give the agent evidence and leave it the strategy

**The standard defines success. Plumbline measures the gap. The agent decides how to close it.** The same report must support different approaches, file selections, and batch sizes. Step order makes results predictable. It never dictates the next edit.

| Interface | Responsibility |
| --- | --- |
| `mix plumbline` | Show the standard, actual measurements, gaps, and overrides. |
| `mix plumbline.tune --agent` | Report the pilot objectives, required IDs, measurements, and comparison validity as JSON. |
| `mix plumbline.tune --agent --only defect_detection --challenge PATH` | Return detailed outcomes for the selected step and the evidence needed to reproduce them. |
| `mix plumbline.ci` | Enforce approved requirements on the actual checkout. |

A report compares the weakened proof with the original. This excerpt omits the input digests and other steps.

~~~json
{
  "schema_version": 1,
  "scope": "defect_detection",
  "complete": null,
  "objectives": [
    {
      "id": "defect_detection", "dimension": "conformance", "order": 5,
      "metric": "detected", "direction": "maximize", "unit": "defects",
      "target": 1, "baseline": 1, "current": 0, "delta": -1, "gap": 1,
      "required": ["lookup.exact_follows_alias"], "status": "fail",
      "evidence": {"cases": [
        {"id": "lookup.exact_follows_alias", "obligation": "llmdb.lookup.I1",
         "proof": "test/contracts/proofs/lookup_contract_test.exs", "result": "survived"}
      ]}
    }
  ]
}
~~~

The obligation, challenge, reference behavior, and evaluation settings stay fixed. The test is the object of this comparison. An edit to the proof changes the verifier digest. It invalidates ordinary test deltas. A defect comparison can still measure the change in detection.

### Comparison rules

A step can require preservation against an explicit baseline. Credo reports each new finding ID even when the total falls. Conformance reports each case transition even when the number of passing cases stays the same. Read the absolute target and the preservation result separately. Changed policy or incomplete evidence leaves preservation unverified.

- Return one versioned JSON document on stdout and logs on stderr. Include all objectives in the full summary. Give each step a stable ID, dimension, order, target, unit, direction, actual value, status, and evidence reference. No repair prompts or ranked actions.
- Derive the gap from each threshold or the missing IDs. Delta is current minus baseline. Report coverage changes in percentage points with the eligible and covered counts. For a full test inventory, save and compare `--only tests` reports. They include added and removed IDs even if totals stay constant. The full summary keeps counts, the inventory digest and non-passing cases. If an inventory changes and the baseline omits passing cases, the ID difference is null. Never average unrelated measures.
- The host can supply a saved assessment with `--against PATH`. Without one, baseline and delta are null. Never infer a baseline from the previous command. Comparing six findings with fourteen always gives −8. Comparing the same six with six gives zero. A read never records a trial, moves a baseline, or spends an attempt.
- Identify changes to policy, exclusions, tools, fixture scope, and verifiers. Mark incompatible comparisons `incomparable`. A protected regression remains visible even if another metric improves. The agent owns candidate retention and the budget. The maintainer approves changes to behavior and protections.
- Report `pass`, `fail`, or `unverified` for each requirement. Include the reason for missing evidence and use null for unknown measurements. Only a full assessment can report overall completion. A protected subset can pass CI while the full standard still has gaps.
- Detailed evidence includes rule, symbol, file, line, and witness when available. For API differences show changed exports. For obligations show the declaration, test IDs, and outcomes. For graph tools identify the source and limits of each link.

### Reproducibility is a requirement from day one

**Determinism.** The same resolved standard, source snapshot, evidence inputs, toolchain, and execution settings must produce the same ordered findings, values, and verdicts. Given the same comparison references and scope, the agent must also receive identical deltas and evidence IDs.

**Idempotence.** Running any step or the entire standard twice must leave the assessed project, configuration, approved evidence, and lock unchanged. A repeated assessment creates no new requirement, improvement, or trial. Never fix, update snapshots, approve a lock, or lower a target while measuring.

- Identify the effective standard by a canonical digest of the ordered definitions, versions, plugin rules, thresholds, and overrides. Track the source and evidence digest separately. Include uncommitted changes, tool versions, declared environment inputs, seeds, fixtures, exclusions, and case inventory. Detect changed inputs during a run and discard stale results.
- Sort unordered collections and file discovery results. Preserve declared step order. Use relative paths and stable case IDs. Identify findings by rule, symbol, and normalized expression with multiplicity. Keep timestamps, elapsed time, absolute roots and run IDs outside the canonical result.
- Run tools with fixed settings in an isolated workspace. Keep builds, indexes, coverage output, and caches outside measured inputs. Stage generated files such as Covenant coverage reports in scratch space. A warm cache and a cold run must agree. Never treat a cached pass as a fresh CI run.
- A tool that depends on a live service, sampling, elapsed time, or an unpinned model can supply advisory evidence only. A deterministic step can evaluate a fixed, identified recording. If identical inputs yield conflicting results, surface the conflict as unverified and block promotion. Never choose the best run.

## 5. Keep the ambitious design conditional on the evidence

If the pilot succeeds, evolve the same ordered checks into composable, versioned standards. Each step declares what to measure, the unit, and what passes. A plugin collects the evidence. A dimension groups related steps. Keep three default dimensions. No levels or aggregate quality score. Ship opinionated Elixir, library, and Phoenix standards as their adapters become available. Allow organization packages and local standards to use the same declarations.

Use core Elixir data for built-in, packaged, and local standards. Ordinary functions can return a new struct with an updated list of steps. The pilot uses a fixed step list. This example shows how a future consumer could reuse that data.

~~~elixir
alias Plumbline.Standard

pilot = Standard.for_project(Plumbline.Plan.current())
implementation = Enum.filter(pilot.steps, &(&1.dimension == :implementation))
%Standard{pilot | id: :local, version: "1.0.0", steps: implementation}
~~~

Keep selection explicit. Reject duplicate step IDs, invalid targets, and unknown measurements. Preserve list order. Include effective settings in the digest. Treat a changed target or test exclusion as a policy change. Require maintainer review for changes to intended behavior or approved protections. Test files supply evidence. They cannot choose the standard.

## 6. Delivery order and stopping points

| Order | Owner and deliverable | Evidence before proceeding |
| --- | --- | --- |
| 1 · Calibrate | Plumbline developer repeats the LLMDB controls in section 1. | The two cases reproduced twice in isolation. Next, package the fixtures and expected outcomes for independent replay. |
| 2 · Prepare | Maintainer freezes the cases and acceptance rules. Developer prepares the smallest offline comparison harness. | Reference repairs pass. Broken variants fail for the right reason. Hidden cases cannot leak into the feedback. |
| 3 · Compare | Experiment operator runs A, B, and C. Independent reviewer scores the patches. | One paired results table with raw counts, costs, and invalid runs. Mike decides whether the added evidence earned its cost under section 2. |
| 4 · Deliver | If justified, the developer ships the smallest useful evidence interface and tests it on a second package. | Identical cold, warm, and relocated results. No input changes. For C, a weakened protected proof cannot pass silently. |
| 5 · Expand | Maintainers adopt only the extensions supported by consumer needs. | A second consumer demonstrates reuse. Each new step has a pass, fail, and unavailable fixture. |

### Later extensions

- **Tune experiments.** Compare agent strategies on matched inputs with held-out repositories. Keep the study optional and the basic command offline. [Tune uses Plumbline in development](../tune/mix.exs), so use an isolated worker only when the study requires it. Keep history in the host unless a real consumer needs more.
- **Analysis.** Add Reach for declared boundaries, ExAST for syntax patterns, and Ragex for caller suggestions. A graph link can guide an edit. An empty caller list cannot justify deleting an API or skipping tests. Reproduce the [LLMDB comparison](codex://threads/01a27b54-22d6-7bd2-9bb0-8a68d1a72706) where the tested queries missed 39 direct function-to-test-file links.
- **Stronger evidence.** Add seeded properties, state models, bounded model checking, and formal proofs where useful. Identify assumptions, scope, and the link to the implementation. A proof about a model covers only its stated claim.
- **Independent reconstruction.** Let an isolated agent rebuild a component from its specification and public dependencies. Compare both implementations on hidden cases. Classify differences as implementation errors, ambiguous requirements, or faulty expectations. Success increases confidence within the tested scope.

The [optimist review](codex://threads/01a27f0b-0a27-7c41-b7cb-039969115be9) proposed protecting defect detection. The [adversarial review](codex://threads/01a27f0a-fd12-7013-8d12-5ac27834d608) challenged the cost of the framework and exposed the alias collision. The first product decision is whether those stronger checks help agents produce better repairs.
