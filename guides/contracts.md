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
passing bindings to a declared case or obligation. A test with two
obligation IDs supplies two bindings.
`obligations` counts the distinct IDs in scope, including missing required
IDs. An unrelated passing test adds only to `tests`. Check the verdict
and findings before you use these counts.

- **Declarations.** The `obligations` objective checks that each required ID
  has a written declaration with a must statement. It runs no tests.
- **Passing proofs.** The `obligation_tests` objective binds each native case
  to exactly one test. An assertion failure is a violation. Missing,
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
