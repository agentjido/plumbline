# Protect APIs and behavior

An API contract records public declarations. A behavior contract links a
promise to a test.

## Protect a public API

Generate each public module's contract once. Review it and keep it in Git.

```sh
mix plumbline.api.generate MyPackage
mix test test/plumbline
```

The test in `test/plumbline/api/` compares the compiled module with the
reviewed declarations. Additions, removals and changed types fail the check.
Restore the API or request review. Never regenerate tests to pass CI.

## Gherkin features

Use a `.feature` file when the people who approve the business rule need
to read its acceptance tests. Plumbline finds these files under
`test/plumbline/behavior/`, including subdirectories. A feature works
without a manifest, configuration change or additional dependency.

Choose one source for the list of required cases.

- Keep a plain ExUnit test for a code detail.
- Use named cases in `standard.exs` if the team already reviews the rule
  in Elixir. The climb can find a missing test from that list alone.
- Start with a feature if a reviewer wants to specify a rule before
  anyone writes the test. For example, the tests for current cases can
  all pass while the climb reports a missing proof for a new case.

Plumbline matches IDs and checks test results. It cannot tell whether
an assertion proves a sentence. An optional `@covers` file can say the
opposite of the test and still pass the ID check. Review the assertions
before you approve the file.

For example, an expired subscription can still receive signals. A worker
can finish an existing claim but cannot start a new one. Save this rule as
`test/plumbline/behavior/subscription.feature`.

```gherkin
@obligation:BR-001
Feature: An expired subscription permits collection and completion of existing work

  @scenario:accept-incoming-signals
  Scenario: Accept incoming signals
    Given the subscription has expired
    When an authenticated webhook arrives
    Then the service stores the signal

  @scenario:prevent-new-claims
  Scenario: Prevent new claims
    Given the subscription has expired
    And a signal is available
    When an agent requests a claim
    Then the service rejects the request
    And the signal stays available

  @scenario:complete-existing-work
  Scenario: Complete existing work
    Given an agent holds a claim
    When the subscription expires
    Then the agent can complete that claim
```

Bind each whole scenario to one primary ExUnit test. Put the tests in
`test/plumbline/behavior/subscription_test.exs`. Replace the sample
`Subscription` calls with the application boundary that enforces the rule.

```elixir
defmodule SubscriptionTest do
  use ExUnit.Case
  @moduletag obligation: "BR-001"

  @tag scenario: "accept-incoming-signals"
  test "an expired account can receive a signal" do
    assert :stored = Subscription.receive_signal(:expired, :authenticated)
  end

  @tag scenario: "prevent-new-claims"
  test "an expired account cannot claim available work" do
    assert {:denied, :available} = Subscription.claim(:expired, :available)
  end

  @tag scenario: "complete-existing-work"
  test "an agent can finish work that it has claimed" do
    assert :completed = Subscription.complete(:expired, :claimed)
  end
end
```

### Run a feature

```sh
mix plumbline.behavior
mix plumbline.behavior --feature subscription
mix plumbline.behavior --scenario prevent-new-claims
mix plumbline.behavior --feature BR-001 --scenario prevent-new-claims --agent
```

The first command runs all named local cases, including those declared
in `standard.exs`. Select a feature by its filename without the extension
or by its obligation ID. Select a scenario by its ID or use the complete
ID, such as `BR-001/prevent-new-claims`. If two features match, supply
the obligation ID. An empty or ambiguous selection fails.

Mix loads the local behavior test files. Plumbline excludes other declared
tags and keeps the project's ExUnit exclusions. A failed or unverified
selection returns a nonzero exit status. These commands leave the last
full assessment unchanged. Use `mix plumbline --only obligations` to
include unnamed requirements and Covenant proofs.

### Describe an existing standard

If `test/plumbline/standard.exs` already declares the named cases, keep
its IDs, expected results and tagged tests. Add a file under
`test/contracts/features/` and use `@covers:ID` on the first line.
For example, Plumbline's `proofs.feature` starts with this case.

```gherkin
@covers:plumbline.proofs.I1
Feature: Each required case needs one passing test

  @scenario:identity
  Scenario: Keep the case identity when a test changes its name
    Given a scenario has a passing test
    When the maintainer renames the test or changes the execution order
    Then the scenario keeps its ID
```

The complete file must cover every named case exactly once. Unknown
requirements, duplicate files, extra cases and missing cases fail the check.
The manifest still supplies the expected result and the code boundary.
Review the prose against both the manifest and the test assertions.

Use `mix plumbline.behavior --feature proofs` in the Plumbline checkout.
The four cases use the same tests as the existing standard. The new file
gets its own `contract` entry in the lock preview. The approved behavior
digest stays the same. The new entry protects the file after maintainer
approval. Until then, CI validates it when present.

### Read the result

1. Run `mix plumbline.ci`. A missing, duplicate, skipped, excluded or
   failing test blocks CI. An exception leaves the result unverified.
   Extra passing tests cannot cover a missing scenario.
2. Run `mix plumbline.climb --limit 1`. If the second test is missing,
   the repair asks for a passing test for `BR-001/prevent-new-claims`.
   Syntax errors identify the feature file and line.
3. Run `mix plumbline --only obligations` to see the passing count for each
   feature, for example `BR-001 · 2/3 scenarios passed`. Add `--agent`
   for JSON. Each row in `scenarios` includes the ID pair, feature title,
   expected result, status and matching test location when available.
   For a Gherkin case, `feature_file` identifies the source and `steps`
   contains the scenario text. If the test run is incomplete, every
   scenario is unverified. Use `mix plumbline --report --agent` to read
   saved case IDs and outcomes in `observations.obligations.cases`.
4. Fix the test or the application. Run CI again. A complete result here
   has three passing proofs for one obligation. Use `mix plumbline.lock`
   to preview protection. A maintainer must review changes to the rule,
   tests or fixtures. See [CI and locks](ci-and-locks.md).

### Climb a scenario as an agent

Run `mix plumbline.ci`, even when you expect it to fail. Then read
`mix plumbline.climb --agent --limit 1`. This command returns JSON even
when the last assessment failed. Read `ci` for the verdict. The list of
repairs can include optional work after CI passes.

| First action | What to do |
| --- | --- |
| `measure` | Run the command in `refresh`. The evidence is missing or stale. |
| `review_contract` | Stop. Check the declaration or protected files with the maintainer. |
| `add_proof` | Read `scenario.expected` and any `steps`. Add one tagged ExUnit test for the complete case. |
| `inspect_failure` | Reproduce the failure at the reported test location. Keep the approved rule fixed. |
| `verify_evidence` | Check for duplicate tags, exclusions, skipped tests or errors. Keep the project exclusions in force. |
| `strengthen_proof` | Compare the surviving change with the rule. Add a missing assertion if the rule requires it. |
| `review_proof` | Keep the approved proof. Add a separate test for an existing requirement or ask the maintainer to review a change. |
| `inspect_challenge` | Check timeouts, compilation and review decisions before changing a test. |
| `inspect` | Read the diagnostic for the other check or for an incomplete run. |

Use the `run` argument list on a CI repair to check just that ID.
An advisory proof repair supplies the command to repeat the challenge.
Run `mix plumbline.ci` again to refresh the assessment. Require a fresh
pass and the same `specification` value. This digest identifies parsed
local requirements and their optional descriptions. It excludes the
implementation, proof code and fixtures. A missing or invalid local
specification gives `null`. Compare the value with the one you saved
before editing. Each feature also reports its source and lock status.
Only a maintainer can approve protection.

An obligation can still have survivors when it has no repair. Check
`proof_strength[].triage.action` for a [review stop](#decide-when-to-stop).

**Challenge a new proof before you trust it.** For example, a repository
maintainer must make no write attempt after access is revoked. A host can
block the write. An assertion that checks only `result.applied == []`
then passes even when the maintainer tried to write. Check
`result.attempts == []` too. In an isolated copy, make the retry use
the old permission. Confirm that this case fails. Restore the correct
code and check that an authorized write still succeeds. Keep the same
rule for both runs.

You can also run `mix plumbline.challenge hozen.retry.I1 --module Maintainer`
in a project with that obligation and module. This focused check runs the
tagged proofs for the obligation. Put the positive control in the proof
if it is needed to distinguish correct behavior from a disabled operation.
Review each surviving change. The challenge samples possible defects.
It cannot certify that the proof covers every outcome in the prose.

### Supported syntax

- Use `@obligation:ID` for a new requirement or `@covers:ID` for an
  existing one. Write one `Feature: title` per file. The title
  states the promise. Give each scenario an `@scenario:ID` and a
  `Scenario: title`. Put each tag on its own line.
- Start IDs with an ASCII letter, digit or underscore. Later characters
  can also be dots and hyphens. Obligation IDs must be unique across
  features, native declarations and Covenant pages. Scenario IDs must
  be unique within the obligation. Keep IDs stable when wording changes.
- Use one `Given`, one `When` and one `Then`, in that order. Add `And`
  or `But` lines to any step. Use one line per step. Blank lines and
  full-line `#` comments are allowed.
- This English subset rejects unsupported syntax such as backgrounds,
  outlines, tables and extra tags. Plumbline reads the text as data.
  ExUnit runs the test. No step definitions or model calls are required.

Review the assertions against **each** expected outcome. A passing test
alone cannot show that a developer checked every sentence. For an agent,
the host must supply authorized evidence. For example, check attempts
when the promise forbids a merge request. A denied attempt is still an
attempt. Keep runtime access control in the host.

Use `mix plumbline.tune --agent --only obligation_tests` for a comparison
of tagged proofs. Feature edits change the specification. For mutation
checks on a standalone feature, select the obligation ID and supply
`--module` because business prose does not identify an Elixir module.

## Declare a requirement

Add requirements to `test/plumbline/standard.exs`. Add this path to
`:test_ignore_filters` in `mix.exs` so Mix skips it during test discovery.

```elixir
[
  %Plumbline.Standard.Requirement{
    id: "catalog.lookup.I1",
    boundary: "Catalog.lookup/2",
    must: "Resolve aliases in alias mode.",
    cases: %{"alias" => "Resolve short to vendor/model:stable."}
  }
]
```

Use one tagged test per case in `test/plumbline/behavior/lookup_test.exs`.
Assume the catalog contains the alias `short`.

```elixir
defmodule Catalog.LookupTest do
  use ExUnit.Case
  @moduletag obligation: "catalog.lookup.I1"

  @tag scenario: "alias"
  test "alias lookup returns the canonical ID" do
    assert {:ok, "vendor/model:stable"} = Catalog.lookup("short", match: :alias)
  end
end
```

## Product boundaries

Decide which question you need to answer.

* **What must never happen?** Use a requirement with `must_not`, a reason
  and at least one named case. Each case needs a primary ExUnit proof.
* **What work belongs outside this package?** Use an exclusion. Give it
  a stable ID, a capability and a reason. Review it even when CI passes.

These examples are proposals from an isolated pricing trial. They do
not change the approved scope of either package.

```elixir
# test/plumbline/standard.exs
[
  %Plumbline.Standard.Requirement{
    id: "llmdb.pricing.N1",
    boundary: "LLMDB.Pricing.resolve/2",
    must_not: "quote a price if the discount depends on an unknown API",
    reason: "The caller must supply the missing fact before it can use a price.",
    cases: %{"missing_api" => "Return a missing context error for api without a price."}
  },
  %Plumbline.Standard.Exclusion{
    id: "llmdb.scope.X1",
    capability: "Retrieve live prices from a provider while resolving a quote",
    reason: "A quote must depend only on the supplied tariff and context.",
    check: {:direct_dependency, :req_llm}
  },
  %Plumbline.Standard.Exclusion{
    id: "llmdb.scope.X2",
    capability: "Calculate the final invoice",
    reason: "The billing application owns quantities, rounding and tax."
  }
]
```

Use exactly one of `must` and `must_not`. Existing `must` requirements
work without changes. Use unique IDs across requirements and exclusions.
Give a negative case a stable name. You can describe it in Gherkin with
the same IDs. A word such as “never” in a feature title has no special effect.

```gherkin
@covers:llmdb.pricing.N1
Feature: Never infer a quote from missing API context
  @scenario:missing_api
  Scenario: A tariff requires an API
    Given a discount applies only to batch requests
    When the caller omits the API
    Then the resolver identifies api as missing and supplies no price
```

Assert the exact result. A timeout or an unrelated error must not satisfy
the test. The example uses the trial package's local tariff fixture.

```elixir
@tag obligation: "llmdb.pricing.N1", scenario: "missing_api"
test "a missing API prevents a quote" do
  model = File.read!("test/plumbline/fixtures/pricing.json") |> Jason.decode!()

  assert {:error, {:missing_context, ["api"]}} =
           LLMDB.Pricing.resolve(model, meters: ["input_tokens"])
end
```

### Read the boundary in the climb

```shell
mix plumbline.behavior --scenario llmdb.pricing.N1/missing_api --agent
mix plumbline.ci
mix plumbline.climb
mix plumbline.climb --agent --limit 1
```

The focused command checks the selected case. Use full CI to check the
complete standard, including dependency exclusions. An excerpt from a
passing climb follows.

```text
Product boundaries · Scope changes require maintainer review.
  llmdb.pricing.N1 · pass · LLMDB.Pricing.resolve/2 must not quote a price if the discount depends on an unknown API
    Reason · The caller must supply the missing fact before it can use a price.
  llmdb.scope.X1 · declared exclusion · Retrieve live prices from a provider while resolving a quote
    Reason · A quote must depend only on the supplied tariff and context.
    Forbidden direct dependency :req_llm · clear. Direct dependencies returned by mix.exs in this Mix environment, including optional and environment-limited entries. Does not inspect transitive dependencies, runtime calls or the capability itself.
  llmdb.scope.X2 · declared exclusion · Calculate the final invoice
    Reason · The billing application owns quantities, rounding and tax.
    No technical check. Requires judgment.
```

The agent reads `boundaries` outside the repair limit. Each entry gives
its ID, reason, protection and status. `scope_change` is `maintainer_review`.

| Evidence | Next action |
| --- | --- |
| A negative case failed or a direct dependency is forbidden | Use `restore_boundary` to investigate the failure and restore conformance. |
| A required test is missing, skipped or inconclusive | Supply the missing proof or resolve the evidence gap. CI cannot verify the rule. |
| An exclusion is `declared` | Read the reason. A null `check` means there is no technical check. |
| The proposal changes an approved declaration or proof | Stop that change at `review_contract`. Continue independent repairs. |

The only supported exclusion check inspects the dependency tuples from
the current Mix project. It catches an optional or test-only declaration
in that list, even when the package is absent. That can be too broad for
a rule about production use alone. It can miss another environment's
conditional dependencies, an indirect dependency or a direct HTTP call.
A clear check says only that this name is absent from the list. The
exclusion always stays `declared` and adds no passing tests.

Use `PLUMBLINE_BASE_LOCK` in CI with an independent copy from the approved
revision. The behavior lock covers the manifest and primary proofs. Check
the lock preview for separate feature and additional proof entries.
Local protection alone cannot establish approval. A new local lock, a high
score or a survivor annotation cannot grant permission to change scope.
An agent can add an [independent proof](#strengthen-a-protected-case)
and challenge it without editing the existing test.

For example, run `mix plumbline.challenge llmdb.pricing.N1` in the trial
project. Use [comparison tests](#sort-the-survivors) before claiming a
new detection. A change can escape a named proof and still fail another
ExUnit test. The Gherkin file explains the rule. The assertions decide
if this input violates it.

### Check an attempted write

Run `mix test test/plumbline/lock_boundary_test.exs` in the Plumbline
checkout. The test uses a disposable project and a proposed negative
case, `plumbline.lock.N1/read_only`. A seeded climb writes to the lock and
restores the original bytes. A final byte comparison passes. An observer
detects two successful writes and the stronger assertion rejects the seed.
An explicit lock update in the fixture confirms that the observer sees
a successful rename. A rejected exclusive write still counts as an attempt.

The observer traces `:file.write_file/3` and `:file.rename/2` in the command
process. Other file operations, path aliases and child processes can escape
this check. Use operating system controls if the host needs to prevent writes.

## Covenant declarations

Plumbline also reads Covenant files that match
`test/contracts/**/*.obligations.md`. Each `###` heading names an obligation
ID. Tune reports the Covenant `scope` as `boundary` and removes enclosing
backticks. Without a scope, the boundary is `null`. The `must` text is the
declared promise and the `expected` value of each proof.

Tests can live beside the code they verify under `test/`. Plumbline reads
the project's Covenant `:test_paths` directories and file patterns under
`test/`. It keeps the tests in `test/contracts` and the project's exclusions.
For example, `config :covenant, test_paths: ["test"]` selects the full test
directory. Only passing tests with matching IDs count as proofs.

Start each Markdown page with a module list between two `---` lines.
Use `modules: [Pricing, Pricing.Band]` or a block list.

```text
---
modules:
  - Pricing
  - Pricing.Band
---
```

Use unquoted Elixir aliases. Move other metadata and comments outside
the header. Plumbline reads only this list and rejects other YAML syntax.

A page with only retired IDs can declare `modules: []`. Every active ID
still needs a module owner, a `must` statement and a passing proof.

## Three kinds of evidence

Run `mix plumbline --only obligations --agent` for three counts.
`tests` counts executed tests in the selected files. `proofs` counts
passing bindings to a declared case or obligation. Additional tests for
one named case increase `tests` and leave the case count unchanged. A test with two
obligation IDs supplies two bindings.
`obligations` counts the distinct IDs in scope, including missing required
IDs. An unrelated passing test adds only to `tests`. Check the verdict
and findings before you use these counts.

- **Declarations.** The `obligations` objective checks that each required ID
  has a written declaration with a must statement. It runs no tests.
- **Passing proofs.** The `obligation_tests` objective binds each native case
  to exactly one primary test and requires every additional test to pass.
  An assertion failure is a violation. Missing,
  duplicate or skipped tests and exceptions leave the case unverified.
- **Defect detection.** Tune checks a trusted runner's report against
  `test/fixtures/defect.json`. A proof detects the defect if it passes on
  clean code and fails at the expected assertion on defective code.

```sh
mix plumbline.tune --agent --only obligations
mix plumbline.tune --agent --only obligation_tests
mix plumbline.tune --agent --only defect_detection --challenge /tmp/challenge.json
```

A passing proof cannot show that the specification is complete. See
[Enforce a standard in CI](ci-and-locks.md) to protect approved contracts.

## Challenge a proof

Use this form for a single observable result. For a package with
`Pricing.short?/1`, add the following to `test/plumbline/standard.exs`.
Keep the test discovery setting from [Declare a requirement](#declare-a-requirement).

```elixir
[
  %Plumbline.Standard.Requirement{
    id: "pricing.I1",
    boundary: "Pricing.short?/1",
    must: "The short band includes 100,000 tokens and stops there."
  }
]
```

Put the proof in `test/plumbline/behavior/pricing_test.exs`.

```elixir
defmodule PricingTest do
  use ExUnit.Case

  @tag obligation: "pricing.I1"
  test "the short band ends at 100,000 tokens" do
    assert Pricing.short?(100_000)
    refute Pricing.short?(100_001)
  end
end
```

```sh
mix plumbline.ci
mix plumbline.challenge
mix plumbline.climb
```

CI checks the written requirement and its passing proof. The challenge
runs the proofs against one changed expression at a time. The first
assertion catches a change from `<=` to `<`. The second catches an increase
from `100_000` to `100_001`. Use `cases` and `@tag scenario:` when more
than one result needs its own test.

The worker runs in `MIX_ENV=test` and leaves source files unchanged.
It uses the project's test helper, timeout settings on individual tests
and exclusions. Run it in a trusted project with isolated test data.
A test VM does not isolate a database, network connection or file system.
The same proofs must pass on the original before and after mutation.
A missing, skipped or excluded proof stops the run.

### Select the code

With no arguments the command selects every group. A native group uses
its full obligation ID. A Markdown group uses the page path under
`test/contracts`. For example, `billing/band.obligations.md` becomes
`billing.band`. The command tests the modules named in the boundary or
the page's `modules` list. It operates on the whole module.

```sh
mix plumbline.challenge pricing.I1
mix plumbline.challenge pricing.I1 --control test/pricing_test.exs
mix plumbline.challenge billing.band --only m001,m004
mix plumbline.challenge pricing.I1 --module Pricing
mix plumbline.challenge rules.I1 --macros --caller lib/client.ex
```

- Use `--only` with IDs from the same source revision. Use `--module` for
  an explicit project module. These runs write to the `focused/` folder
  and cannot replace complete evidence.
- Macro bodies need `--macros`. Repeat `--caller` for application sources
  in compilation order. Plumbline recompiles the tests automatically.
  For a protocol implementation, specify the implementation module such
  as `Label.Map`. Shared implementations have one site and all affected
  module names.
- The default seed is 0. The default per-test timeout is 3000 ms.
  Use `--seed` and `--timeout` to reproduce another run.

### Improve a passing proof

Start with `mix plumbline.ci`. Read `mix plumbline.climb --agent --limit 1`.
After CI passes, each named local obligation has an entry in
`proof_strength`. The climb reads evidence. Only the challenge command
runs the mutation tests.

1. For `unmeasured` or `unverified`, run a fresh challenge. Use the
   `run` argument list when the standard specifies a boundary. For
   `select_module`, read the tagged test and append the module name to
   `command_prefix`. For example, run
   `mix plumbline.challenge order.I2 --module Delivery`.
2. Read the climb again, including when the challenge exits with code 1.
   Save the JSON and the file named by `report` before repeating the run.
   [Sort the survivors](#sort-the-survivors). Check the source location and mutation
   against the business rule. With one case the repair includes its
   steps and test location. With several cases the repair identifies
   the group. Inspect its cases to decide which assertion is missing.
3. Keep the rule and implementation fixed. Strengthen the proof if it is
   open for changes. If the proof is protected, [add a separate test](#strengthen-a-protected-case).
   Changes to the approved files need maintainer review.
4. Run CI again. Repeat the same challenge and read the climb. A proof
   edit invalidates earlier measurements across the project. Compare
   `specification` and `challenge_set` before comparing detection counts.
   The second digest identifies the engine, selected sources, options
   and generated changes. Also check the diff for changes to fixtures,
   test setup and other inputs. These digests alone cannot show that
   the test environment stayed the same.

For example, a delivery rule charges $5 below $50 and gives free delivery
at $50 and above. A test for $60 passes even if `>= 50` changes to `> 50`.
An agent used the surviving change to select the two boundary checks.

```elixir
@tag obligation: "order.I2", scenario: "fee"
test "domestic delivery fee" do
  assert Delivery.fee(49) == 5
  assert Delivery.fee(50) == 0
  assert Delivery.fee(60) == 0
end
```

In the offline trial, the original proof caught 5 of 10 changes. The
three assertions caught all 10. The separate returns proof caught the
same 5 changes in both runs.

The `scope` field distinguishes a complete run from a module selection.
The latter covers only the specified modules. A current complete run
takes priority. Runs with `--only`, stale reports and damaged files give
no strength credit. A shared detection counts once for the group and
once for each case that caught it. A change is unique to a case if no
other case caught it.

### Sort the survivors

The first change in a module can be unrelated to the feature. Start with
`proof_strength[].triage.groups`. Each group lists mutation IDs by function.
Read the corresponding `mutants` in the report for the exact edits. Check
the scenario, public input contract and current proof before writing a test.

- `reach` counts open survivors in functions called or uncalled during
  the original proof run. The counter includes all processes in the
  worker, including setup. A call does not show which branch ran. An
  uncalled function can still matter to a different input. A missing
  counter, shared implementation or macro run leaves reach unknown.
- `coverage` counts open survivors by the result of separate comparison
  tests. Without controls this is `unmeasured`. A change in a called
  function that the selected tests missed comes first. Check unknown
  evidence before ruling out a gap. Changes detected elsewhere and
  functions outside the observed calls stay visible.

To see which changes other ExUnit tests already detect, select one
group and repeat `--control` for each relevant file. For example,

```sh
mix plumbline.challenge pricing.I1 --control test/pricing_test.exs \
  --control test/tariff_test.exs
mix plumbline.climb --agent --limit 1
```

Use local `test/**/*_test.exs` files separate from the group's proof
files. Controls cannot run with `--macros`. After restoring the original,
the worker checks the comparison tests, replays only surviving changes,
then checks the original again. Missing, skipped, excluded or failing
baseline tests invalidate the run. This extra work runs only on request.

The report maps each survivor ID to `controls.results[ID].failed` and
`inconclusive`. Look up test locations in `controls.tests`. Only a failure
detects a change. A timeout or invalid test alone is inconclusive.
An empty failure list with no inconclusive tests means that this selection
missed the change. It says nothing about other tests. Controls never
earn proof credit, change the score or resolve a survivor.
Repeat the same control files before and after a proof edit. Their names
and contents affect `challenge_set`.

### Decide when to stop

Read `triage.action` after each challenge.

| Value | Next step |
| --- | --- |
| `review` | Find a supported input that produces the wrong promised result on the changed code. Apply `stop_when` even if some changes remain. |
| `inspect_challenge` | Check the report for incomplete comparisons, timeouts, compilation failures or stale reviews. |
| `stop_for_review` | Each remaining candidate was detected elsewhere or was outside observed calls. Pause unless you have a concrete example for this rule. The climb leaves the repair slot available. |
| `complete` | This challenge has no unresolved findings. Check the counts for invalid changes and reviewed survivors. |

Try other supported ways to express the same input. Keep the requirement,
implementation and fixtures fixed. Compare the sets of detected IDs.
Check for lost detections even when the total rises. Stop if the remaining
changes need a new business decision or you cannot demonstrate a broken
promise. Report the open questions and evidence limits. Only a maintainer
can classify survivors. A pause leaves the challenge exit status unchanged.

For example, a retry must make no write attempt after permission is
revoked. Checking only completed writes detected 2 of 10 mutations.
Checking attempts as well detected 6. A separate test for authorized
writes detected the remaining 4. The climb returned `stop_for_review`.
The agent left the authorized case in its own test.

### Strengthen a protected case

Keep the approved primary test in `test/plumbline/behavior/`. Put each
new assertion in an ExUnit test under `test/contracts/strength/` with
the same obligation and scenario tags. For example, a price can have
the correct amount and the wrong unit. In LLMDB, the original test
checked the rate and the number of units. A separate test checks the unit.

```elixir
@tag obligation: "llmdb.pricing.I1", scenario: "batch"
test "the batch price is per million input tokens" do
  assert {:ok, %{rates: %{"input_tokens" => %{per: 1_000_000, unit: "token"}}}} =
           Pricing.resolve(@model, meters: ["input_tokens"], context: %{api: "batch"})
end
```

Use the same fixture and call as the primary test. Run
`mix plumbline.behavior --scenario llmdb.pricing.I1/batch --agent`.
The result keeps the primary `test_id` and lists the new test under
`additional`. A second primary, a missing primary, an unknown case or
a skipped additional test blocks the check. Each additional test must
name one case. CI, the focused run and the challenge use the same tests.

The lock preview lists each new file as a separate contract. CI checks
it while it is present. A maintainer can approve the new entry to
protect it against later edits or removal. The behavior digest stays
unchanged.

### Read a result

Open `cover/plumbline/challenges/GROUP.json` for the changes, outcomes,
tests, obligation IDs, unique detections and survivors. Climb shows
a saved result only when the inputs and engine still match. It does not
start a worker or change CI results, locks or Tune comparisons.

| Result | Meaning |
| --- | --- |
| Killed | At least one proof failed. An exception or failed setup can also cause this result. Inspect the test before relying on it. |
| Survived | All selected proofs passed on changed code. Check whether a test is missing. |
| Timeout | A timeout alone gives no detection credit. Review it as a survivor. |
| Invalid | The change did not compile. Exclude it from the score. A run with no valid changes fails. |

Prefer a test for a missing guarantee. If a change should survive, copy
its `at`, `operator` and `mutation` fields into
`test/plumbline/pricing.I1.survivors.json`. For Markdown, replace
`.obligations.md` with `.survivors.json` beside the page.

```json
[
  {
    "at": "lib/pricing.ex:18:25",
    "operator": "string_empty",
    "mutation": "`\"short band\"` → `\"\"`",
    "sort": "log-only",
    "reason": "Only the diagnostic label changes. The selected band is unchanged."
  }
]
```

To migrate a `.survivors.yml` file, convert the list to a JSON array.
Keep all five fields as strings and preserve the exact mutation text.
Compare the records, then remove the old file. The challenge stops if
the old file remains, even when the JSON file exists.

Use `equivalent`, `log-only`, `dead-code`, `timeout`, `evaluation-gap`,
`decision-hole` or `unpromised`. A decision explains a survivor. It does
not increase the score. Missing, duplicate, ambiguous and stale decisions
fail the challenge. Run it again after each edit.

## Migrate from Covenant

1. Capture the existing passing proofs and mutation report before migration.
   Install Plumbline 0.7 and keep Covenant for the first comparison.
   If your lock requires `covenant.check`, plan a maintainer review before
   changing the protected check or proof files.
2. Keep the `*.obligations.md` files. Each page needs a `modules` list
   between `---` lines and a `must` statement for each active ID. Retired
   promises take no tests. When present, `kind` can be `functional`,
   `non-functional`, `persisted-format`, `ordering` or `security`.
   Review exception declarations separately.
3. Replace `use Covenant.Case, component: "billing.band", async: true` with
   `use ExUnit.Case, async: true`. Keep each test, ID, async setting and
   assertion. A list of IDs can bind a test to several promises. Tag every
   test in `test/contracts/proofs/`. Keep unrelated tests outside that
   directory. Convert any comment-based bindings to explicit tags first.
   For a test that proves several obligations, Tune gives each binding
   its own comparison ID. The `test_id` field keeps the original test name.
4. Compare the same groups and test results with `mix plumbline.challenge`.
   Remove the Covenant dependency, its configuration and the old
   `covenant: true` switch after verification. Run `mix deps.unlock --unused`
   and `mix deps.get`. Repeat the checks. Review changes to the protected
   proof files and the retired `covenant.check` lock entry with a maintainer.
   The original lock protects these changes until approval.

The old switch selects native verification during migration. Saved
`tmp/covenant/mutate/*/kill_matrix.json` files remain advisory. Their
source revision is unverified. The native engine does not run Covenant
or require decision records or regeneration templates.
