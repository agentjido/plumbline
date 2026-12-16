# Plumbline plan — can the tests still catch the defect?

**Design for review · 16 December 2026**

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

Use one plain Elixir module that returns ordered data. Start with an LLMDB fixture and the existing tools. The following is a design sketch for the experiment.

~~~elixir
defmodule LLMDB.PilotStandard do
  def steps do
    [
      {:implementation, :tests, [failures: 0]},
      {:implementation, :credo, [findings: 0]},
      {:specification, :obligations, [required: ["llmdb.lookup.I1"]]},
      {:conformance, :obligation_tests, [required: ["llmdb.lookup.I1"]]},
      {:conformance, :defect_detection, [required: ["lookup.exact_follows_alias"]]}
    ]
  end
end
~~~

The last step supplies extra feedback in C. The other four steps describe the same requirements for every arm. It does not change the independent scoring rules. The pilot uses the existing LLMDB file layout. There is no need to migrate a consumer, install Spark, implement inheritance, or introduce a new lock format to run it.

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

| Proposed interface | Responsibility |
| --- | --- |
| `mix plumbline` | Show the standard, actual measurements, gaps, and overrides. |
| `mix plumbline.tune --agent` | Report objectives, protections, comparison validity, and evidence references as JSON. |
| `mix plumbline.tune --agent --only defect_detection` | Return detailed outcomes for the selected step and the evidence needed to reproduce them. |
| `mix plumbline.ci` | Enforce approved requirements on the actual checkout. |

For the pilot, the harness can produce the same JSON from saved results before any new Mix command exists. An illustrative excerpt compares the weakened proof with the original.

~~~json
{
  "schema_version": 1,
  "standard": {"id": "llmdb_pilot", "version": "1.0.0", "digest": "a7f301"},
  "snapshot": "b928fa",
  "comparison": {"baseline": "f131ac", "status": "comparable"},
  "scope": "defect_detection",
  "complete": null,
  "objectives": [
    {"id": "defects.detected", "direction": "maximize", "unit": "defects",
     "target": 1, "baseline": 1, "current": 0, "delta": -1, "gap": 1}
  ],
  "constraints": [
    {"id": "lookup.exact_follows_alias", "source": "pilot", "required": "detected", "status": "fail"}
  ],
  "evidence": [
    {"obligation": "llmdb.lookup.I1", "defect": "lookup.exact_follows_alias",
     "proof": "test/contracts/proofs/lookup_contract_test.exs",
     "baseline_result": "detected", "clean_test": "pass",
     "challenged_test": "pass", "result": "survived"}
  ]
}
~~~

The example uses shortened digests. The pilot constraint is illustrative and has no effect on LLMDB's approved CI policy. Comparing two test versions is intentional here. The obligation, challenge, reference behavior, and evaluation settings stay fixed.

### Comparison rules

- Return one versioned JSON document on stdout and logs on stderr. Include all objectives in the full summary. Give each step a stable ID, dimension, order, target, unit, direction, actual value, status, and evidence reference. No repair prompts or ranked actions.
- Derive the gap from each threshold or the missing IDs. Delta is current minus baseline. Report coverage changes in percentage points with the eligible and covered counts. Report added and removed case IDs even when totals stay constant. Never average unrelated measures.
- The host can supply a saved assessment with `--against PATH`. Without one, baseline and delta are null. Never infer a baseline from the previous command. Comparing six findings with fourteen always gives −8. Comparing the same six with six gives zero. A read never records a trial, moves a baseline, or spends an attempt.
- Identify changes to policy, exclusions, tools, fixture scope, and verifiers. Mark incompatible comparisons `incomparable`. A protected regression remains visible even if another metric improves. The agent owns candidate retention and the budget. The maintainer approves changes to behavior and protections.
- Report `pass`, `fail`, or `unverified` for each requirement. Include the reason for missing evidence and use null for unknown measurements. Only a full assessment can report overall completion. A protected subset can pass CI while the full standard still has gaps.
- Detailed evidence includes rule, symbol, file, line, and witness when available. For API differences show changed exports. For obligations show the declaration, test IDs, and outcomes. For graph tools identify the source and limits of each link.

### Reproducibility is a requirement from day one

**Determinism.** The same resolved standard, source snapshot, evidence inputs, toolchain, and execution settings must produce the same ordered findings, values, and verdicts. Given the same comparison references and scope, the agent must also receive identical deltas and evidence IDs.

**Idempotence.** Running any step or the entire standard twice must leave the assessed project, configuration, approved evidence, and lock unchanged. A repeated assessment creates no new requirement, improvement, or trial. Never fix, update snapshots, approve a lock, or lower a target while measuring.

- Identify the effective standard by a canonical digest of the ordered definitions, versions, plugin rules, thresholds, and overrides. Track the source and evidence digest separately. Include uncommitted changes, tool versions, declared environment inputs, seeds, fixtures, exclusions, and case inventory. Detect changed inputs during a run and discard stale results.
- Sort unordered collections and file discovery results. Preserve declared step order. Use relative paths and stable case IDs. Identify findings by rule, symbol, and normalized expression with multiplicity. Keep timestamps, elapsed time, absolute roots, Spark source locations, and run IDs outside the canonical result.
- Run tools with fixed settings in an isolated workspace. Keep builds, indexes, coverage output, and caches outside measured inputs. Stage generated files such as Covenant coverage reports in scratch space. A warm cache and a cold run must agree. Never treat a cached pass as a fresh CI run.
- A tool that depends on a live service, sampling, elapsed time, or an unpinned model can supply advisory evidence only. A deterministic step can evaluate a fixed, identified recording. If identical inputs yield conflicting results, surface the conflict as unverified and block promotion. Never choose the best run.

## 5. Keep the ambitious design conditional on the evidence

If the pilot succeeds, evolve the same ordered checks into composable, versioned standards. Each step declares what to measure, the unit, and what passes. A plugin collects the evidence. A dimension groups related steps. Keep three default dimensions. No levels or aggregate quality score. Ship opinionated Elixir, library, and Phoenix standards as their adapters become available. Allow organization packages and local standards to use the same declarations.

The following examples describe the proposed destination. Start with plain Elixir lists. Introduce the [Spark DSL](https://hexdocs.pm/spark/Spark.Dsl.html) when real consumers need shared declarations, validated options, and clear conflict diagnostics. The experiment does not depend on it.

### The common Elixir standard

~~~elixir
defmodule Plumbline.Standards.ElixirProject do
  use Plumbline.Standard

  standard :elixir do
    version "1.0.0"

    dimension :implementation do
      step :compile, maximum: 0
      step :tests, requires: [:compile]
      step :format
      step :unused_deps
      step :xref
      step :credo, maximum: 0, options: [strict: true]
      step :coverage, minimum: 90, requires: [:tests]
      step :dialyzer, requires: [:compile]
    end
  end
end
~~~

### A reusable set of component requirements

~~~elixir
defmodule Plumbline.Standards.Contracts do
  use Plumbline.Standard

  standard :contracts do
    version "1.0.0"

    dimension :specification do
      step :components
      step :obligations
    end

    dimension :conformance do
      step :obligation_tests, requires: [:obligations]
    end
  end
end
~~~

### A library combines both standards

~~~elixir
defmodule Plumbline.Standards.Library do
  use Plumbline.Standard

  standard :library do
    version "1.0.0"
    extends [Plumbline.Standards.ElixirProject, Plumbline.Standards.Contracts]

    dimension :implementation do
      step :duplication, using: :ex_dna, after: :credo, maximum: 0
      step :doctor, before: :dialyzer, minimum: 100
    end

    dimension :specification do
      step :public_api, before: :obligations
      step :usage_rules
    end

    dimension :conformance do
      step :api_compatibility, before: :obligation_tests, requires: [:public_api, :compile]
      step :examples
    end
  end
end
~~~

### A Phoenix app makes different choices

~~~elixir
defmodule Plumbline.Standards.Phoenix do
  use Plumbline.Standard

  standard :phoenix do
    version "1.0.0"
    extends [Plumbline.Standards.ElixirProject, Plumbline.Standards.Contracts]

    dimension :specification do
      step :routes
      step :authorization_rules
    end

    dimension :conformance do
      step :route_tests, requires: [:routes]
      step :authorization_tests, requires: [:authorization_rules]
    end
  end
end
~~~

A library has to account for its published API. A Phoenix app has to account for its routes and access rules. Both reuse the same implementation checks and obligation format. Publish a standard only when every required step has an adapter, an objective pass condition, and a failing fixture.

### Local adoption and overrides

A project may select a built-in standard with `[standard: :library]` or a published module such as `[standard: AgentJido.Standards.Library]`. In the proposed library default, the absence of local obligations appears as a specification gap. Require explicit adoption before enforcing new behavioral checks in CI.

**A project override** belongs in `.plumbline.exs`. Omit this file for the library default.

~~~elixir
[
  standard: :phoenix,
  overrides: [coverage: [minimum: 95]]
]
~~~

**A local LLMDB standard** lives in `test/plumbline/standard.exs`. This file is explicitly selected policy. Ordinary test files only supply evidence.

~~~elixir
defmodule LLMDB.Standard do
  use Plumbline.Standard

  standard :llmdb do
    version "1.0.0"
    extends [Plumbline.Standards.Library]

    override :coverage, minimum: 95

    dimension :conformance do
      step :model_id_roundtrip,
        using: :ex_unit,
        requires: [:compile],
        options: [tag: :model_id_roundtrip]
    end
  end
end
~~~

Select the exact file and module in `.plumbline.exs`.

~~~elixir
[standard: {:file, "test/plumbline/standard.exs", LLMDB.Standard}]
~~~

Omit `extends` to define a complete local standard from scratch. Load only the selected file, once per isolated run, before test discovery. Resolve the path from the project root. Fail on a missing file, wrong module, or invalid declaration. Never fall back silently. Both configuration and local standards are executable Elixir. Run them only in a trusted or isolated environment.

An ordinary ExUnit test can supply the local `:model_id_roundtrip` tag. Require at least one matching execution and all required cases to pass. For an ordinary new obligation, add the declaration and tagged proof to the existing step. The proposed evidence layout is separate from the current LLMDB experiment.

~~~text
.plumbline.exs                    selection and overrides
plumbline.lock                    maintainer-approved protections
test/plumbline/standard.exs       optional local standard
test/plumbline/api/               reviewed API declarations
test/plumbline/contracts/llmdb/   obligations with stable IDs
test/plumbline/proofs/            tagged ExUnit cases
~~~

### Composition rules to test when needed

Use a [Spark extension](https://hexdocs.pm/spark/Spark.Dsl.Extension.html) with [nested entities](https://hexdocs.pm/spark/Spark.Dsl.Entity.html) for standards, dimensions, steps, and overrides. Resolve declarations into plain data before any check runs. Keep one evaluator for local, packaged, and built-in definitions.

1. Visit parents left to right. Include each shared ancestor once. Reject cycles, conflicting parent definitions, duplicate step IDs, and invalid anchors.
2. Keep dimensions in first-appearance order. Preserve declaration order within a dimension, including siblings at the same anchor. Apply `before` and `after` within that group. Use `requires` only for actual execution prerequisites.
3. Apply plugin defaults, the declaring step, child overrides, then project overrides. Validate option keys, units, and thresholds. Show each deviation and its source. Resolving LLMDB with a 95% minimum must leave the library default at 90%.
4. Test the same effective standard through every interface. Invalid configuration must be explicit. Keep existing CI protections until a maintainer approves a replacement. Fail closed on an invalid lock, unauthorized policy change, or unverified required check. Never trust a candidate to approve its own policy.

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
