# Plumbline

Plumbline measures Elixir code quality and checks public APIs and behavior
against a project standard. Tune gives coding agents evidence for each
change. Maintainers choose what CI must protect.

[Guides](guides/overview.md) · [Quality steps](#quality-steps) ·
[Commands](#current-command-reference) · [Configuration](#override-defaults) ·
[Contributor docs](https://github.com/agentjido/plumbline/blob/main/docs/README.md) ·
[License](LICENSE)

## Install

Use Elixir 1.20 or a later 1.x release. Add Plumbline to `deps/0` in `mix.exs`.

```elixir
{:plumbline, "~> 0.7.0", only: [:dev, :test], runtime: false}
```

```sh
mix deps.get
mix compile
mix plumbline
```

Read the [first report](guides/getting-started.md), [compare a change](guides/tune.md),
[protect a contract](guides/contracts.md), or [set up CI](guides/ci-and-locks.md).

### Start with a coding agent

Give the agent one prompt in your package.

> Install Plumbline for dev and test. Run `mix plumbline.init` and interview me.

Use a checkout that includes the task. The agent asks for one priority, a
coverage target if applicable, and permission to make one repair. Choose
**plan only** to review the steps first. No agent skill is required.
The [interview guide](guides/getting-started.md#interview) explains how
to check the result.

### Check whether tests catch defects

Declare a promise once and tag an ExUnit test with its ID. Start with
[a single boundary test](guides/contracts.md#challenge-a-proof).

```sh
mix plumbline.ci
mix plumbline.challenge
mix plumbline.climb
```

CI checks each binding. A challenge changes one expression at a time in a
separate test VM. Run `mix plumbline.climb` even if the challenge exits
with status 1. It shows the first change the tests missed in each group.

Plumbline also reads [existing Covenant declarations](guides/contracts.md#migrate-from-covenant).
The mutation operators and parts of the runner are adapted from
[Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543).
See the [MIT notice](LICENSES/Covenant-MIT.txt) for attribution and terms.

## Measure an agent change

Plumbline uses an ordered [Elixir standard](lib/plumbline/standard.ex).
The package supplies the behavior that its users depend on. Compile the
project first. Keep the reports outside the checkout.

```sh
mix compile
mix plumbline.tune --agent --through readable > /tmp/before.json
# Edit the candidate. Run the same checks against the saved report.
mix plumbline.tune --agent --through readable --against /tmp/before.json
mix plumbline.tune --agent > /tmp/full.json
```

Read the JSON fields `status`, `current`, `target`, `gap`, and `delta` on each
objective. A delta is the current value minus the baseline. A null delta means
there is no valid comparison. The command gives evidence and leaves the choice
of changes to the agent. It does not write a baseline or approve a lock.

Tune uses the resolved CI plan. Only a full run can return `complete: true`.
Use `--through readable` for Build, Readable, the test suite and independent
checks. Read `target_met` for this scope. Use `--only STEP` for a single
measurement, such as `credo`, `plumbline_credo`, `coverage`, `obligations` or
`obligation_tests`. Use `--only tests` for the full test inventory. Both
restricted scopes leave `complete` null. Keep the same Mix environment for
the baseline and the candidate. Schema 2 reports use one JSON document on
stdout. Child command logs go to stderr.

With `--against`, read `preservation` separately from the absolute target.
A new Credo finding fails `no_new_findings` even if the total decreases.
For `passing_cases`, inspect `cases.transitions` to see which cases changed.
Each objective lists incompatible inputs. A change to a test helper can
still give a Credo delta. A change to an assertion can still give a detection
delta when the implementation, requirement, fixtures and challenge stay
fixed. Review `policy_changes`, `api` and `behavior` separately. Run
`mix plumbline.ci` to enforce the approved requirements.

## Define required behavior

State each promise in `test/plumbline/standard.exs`. Use a literal list of
[requirement structs](lib/plumbline/standard/requirement.ex). Each case
gives an input condition and the expected result. For example, a catalog
can require two different lookup modes.

```elixir
[
  %Plumbline.Standard.Requirement{
    id: "catalog.lookup.I1",
    boundary: "Catalog.lookup/2",
    must: "Resolve aliases only in alias mode.",
    cases: %{
      "exact" => "Reject the alias short.",
      "alias" => "Resolve short to vendor/model:stable."
    }
  }
]
```

To keep Mix from warning about the declaration file during test discovery,
add `"test/plumbline/standard.exs"` to `:test_ignore_filters` in
[the Mix project](mix.exs). Plumbline reads the declaration separately.

Put one ExUnit test per case in `test/plumbline/behavior/lookup_test.exs`.
Here the fixture provides a model with the alias `short`.

```elixir
defmodule Catalog.LookupTest do
  use ExUnit.Case
  @moduletag obligation: "catalog.lookup.I1"

  @tag scenario: "exact"
  test "exact lookup rejects the alias" do
    assert {:error, :not_found} = Catalog.lookup("short", match: :exact)
  end

  @tag scenario: "alias"
  test "alias lookup returns the canonical ID" do
    assert {:ok, "vendor/model:stable"} = Catalog.lookup("short", match: :alias)
  end
end
```

```sh
mix plumbline.tune --agent --only obligations
mix plumbline.tune --agent --only obligation_tests
mix plumbline --only obligations --agent
```

* `obligations` checks the written standard. IDs and scenario names are
  nonempty strings without a slash or surrounding spaces. Plumbline joins
  them into stable IDs such as `catalog.lookup.I1/exact`.
* `obligation_tests` reports the expected result and the test that ran.
  An assertion failure is a violation. Missing, duplicate, skipped,
  excluded or invalid tests and exceptions leave conformance unverified.
  The gap counts distinct obligations with at least one unresolved case.
  A passing alias test cannot satisfy the exact case.
* The third command runs both checks and exits with a failure if either
  check fails or lacks evidence. CI activates this check automatically
  when the declaration or behavior files exist. Any extra tests in this
  directory must also match a declared case. Covenant declarations in
  `test/contracts` keep their own IDs. Configured IDs add requirements.

Tune reports `boundary` and `must` for both native and Covenant declarations.
It uses the Covenant `scope` as the boundary and removes enclosing backticks.
Without a scope, the boundary is `null`. In `obligation_tests`, each proof
has the same boundary. Its `expected` value is the native case outcome or
the Covenant `must` text. Match proofs to declarations by obligation ID.

To see the declarations and proof results for one boundary, filter a full report.

```sh
jq '.objectives[] | select(.id == "obligations" or .id == "obligation_tests")
    | .evidence.cases[] | select(.boundary == "Catalog.lookup/2")' /tmp/full.json
```

Keep shared fixtures under `test/plumbline/fixtures/`. A
[lock proposal](#protect-an-improvement) can include a separate `behavior`
digest of the declaration and all files under `test/plumbline/behavior/`
and `test/plumbline/fixtures/`. Changes to approved
files require maintainer review. Other helpers and external data are outside
this digest. A passing check cannot establish that the specification is
complete or that a test checks every part of the promise.

Plumbline uses its own [local standard](https://github.com/agentjido/plumbline/blob/main/test/plumbline/standard.exs) and
[tagged tests](https://github.com/agentjido/plumbline/blob/main/test/plumbline/behavior/standard_test.exs).

## Defect detection

A trusted external runner can test one known defect. Keep the expected
identity and project-relative paths in `test/fixtures/defect.json`.

```json
{
  "defect": "demo.accepts_alias",
  "obligation": "demo.lookup.I1",
  "proof": "test/contracts/proofs/lookup_contract_test.exs",
  "test_id": "DemoTest.test lookup",
  "expected_failure": "assert :not_found = Demo.lookup(:short)",
  "transformation": {"file": "lib/demo.ex", "from": ":exact", "to": ":alias"},
  "script": "test/fixtures/demo.exs",
  "fixture": "test/support/demo/contract_fixture.ex",
  "declaration": "test/contracts/demo/lookup.obligations.md"
}
```

Run the proof on clean code and on a copy with the defect. Report
`detected` only for the expected assertion failure after a clean pass.
Use `survived` if the confirmed defect passes the proof. Otherwise use
`unverified`.

Pass the runner's JSON file to
`mix plumbline.tune --agent --only defect_detection --challenge PATH`.
Copy the reference fields into the report. For a native case include
`scenario` in both files. Include the following evidence.

- Supply `snapshot` from `Plumbline.Evidence.snapshot/0`. Use uppercase SHA-256
  digests of the script, fixture and declaration as `challenge_digest`,
  `fixture_digest` and `obligation_revision`.
- Supply `calibration: false`, `baseline: "pass"`, `applications: 1` and
  `defect_confirmed: true`. Include a nonempty `reason` and the `result`.
- For `detected`, use `variant` with `status: "fail"`, `failure: "assertion"`
  and `assertion` equal to the expected failure. For `survived`, use
  `{"status":"pass"}` for the variant.

Save the report outside the measured inputs. Tune runs the clean proofs and
checks the binding, source edit and supplied evidence. The external runner
must independently confirm the defect. Tune never runs a script named by a
report. A report cannot grant CI approval. See the
[executable examples](https://github.com/agentjido/plumbline/blob/main/test/plumbline/defect_challenge_test.exs).

## Check a package

Run this in the project root, including when you have uncommitted edits.

```sh
mix plumbline
```

In an interactive terminal, a spinner shows the active check and elapsed
time. Each completed row summarizes the checks for one level. API and
behavior checks share the Contracts row. The final count includes each
check once. Redirected output has no spinner or color.

```console
  ✓ Build          No warnings or cycles
  ✓ Readable       No Credo findings
  ✓ Tested         42 passed · 96.0% coverage
  ✓ Documented     100% docs and specs
  ✓ Type checked   No Dialyzer errors
  ✓ Contracts      3 API tests · 9 passing proofs · 3 obligations

  PASS  11/11 checks
```

Read the diagnostics below the verdict for failed checks. An exclamation
mark identifies an advisory finding. A change to a protected contract can
fail CI even if every command succeeds. Use `mix plumbline --verbose` to run
the checks with full tool output. Use `mix plumbline --report` to inspect
the last assessment, settings and disabled checks without a new run.

## Inspect the gaps

### Human view

In this example the tests passed, but coverage reached only 86%. The
project must reach 90% for **Tested**.

```console
$ mix plumbline.climb --limit 1
Protected  none
Measured   Readable · 86.0% coverage
Available  Readable · mix plumbline.lock

Next repairs (1 of 1)
  1. Tested · Raise coverage from 86.0% to at least 90%.

$ mix plumbline --only coverage
Coverage fail · 43/50 (86.0%) · target 90.0% · 2 more lines needed
lib/parser.ex  5 missed  42-45,61
lib/options.ex  2 missed  18-19
```

Seven lines were missed. Covering two more of the 50 executable lines
would reach 90%. Start at `lib/parser.ex:42`. If that branch handles a missing
delimiter, add a test that asserts the error the caller should receive.
Run the focused check again, then run `mix plumbline` for the whole package.

### Agent view

Use `mix plumbline --agent` for a fresh assessment. To save a test run, use
`mix plumbline --report --agent` when the last assessment still matches.
Both full views include `observations` keyed by check ID. Each entry has an
exit code, metrics and findings. The full report omits raw command output
and child environment settings. Use a focused check for details. This example
shows coverage in JSON.

```sh
mix plumbline --only coverage --agent
```

```json
{
  "step": "coverage",
  "status": "fail",
  "covered": 43,
  "total": 50,
  "percent": 86.0,
  "threshold": 90.0,
  "gap": 2,
  "files": [
    {"path": "lib/parser.ex", "missed": 5, "lines": "42-45,61"},
    {"path": "lib/options.ex", "missed": 2, "lines": "18-19"}
  ]
}
```

A focused failure returns a nonzero exit code. Read the JSON on stdout
even when the command fails. Plumbline leaves the repair to the agent or
maintainer. It needs no Git history or previous report to assess a folder.

### Command reference

```console
$ mix plumbline --help
Run all enabled checks in the current folder. Use mix plumbline.ci to enforce the result.
Use --report to read the last matching assessment without running checks.

mix plumbline [--agent]                Run a fresh assessment
mix plumbline --verbose                Show tool output and settings
mix plumbline --report [--agent]       Read local evidence
mix plumbline --only STEP [--agent]    Run a focused check
mix plumbline.init                     Prepare a maintainer interview
mix plumbline.ci                       Fail on required findings
mix plumbline.challenge [GROUP ...]    Find changes the proofs miss
mix plumbline.climb                    List repairs from local evidence
mix plumbline.lock                     Preview the project lock
mix plumbline.lock --write             Write the project lock for review

Built-in steps: coverage api examples usage_rules components obligations performance
For a configured plugin with focused/3, use its module name.
```

The default command reports quality failures without failing the shell.
Use `mix plumbline.ci` in a workflow or Git hook to enforce required checks.
Run `mix plumbline --report` after CI to read its result without repeating it.

## Quality steps

This checkout has **26 built-in selections**. The [catalog](lib/plumbline/catalog.ex)
ships with Plumbline. With no configuration file, it selects the defaults below
and checks direct dependencies in the active Mix environment. A repository can
[add a plugin in one line](#add-a-project-plugin) with `plugins:` in
`.plumbline.exs`. This key adds to the defaults. Several selections share one
command.

The five levels are cumulative. A package must pass every earlier level to
reach the next one. Independent checks can fail CI at any level. Without a
lock, all enabled checks are required.

| Level or role | Configuration key | When it runs | What does a pass mean? |
| --- | --- | --- | --- |
| Build | `:compile` | Default | `mix compile --warnings-as-errors` succeeds. |
| Build | `:format` | `.formatter.exs` present | `mix format --check-formatted` finds no differences. |
| Build | `:unused_deps` | Lockfile present | `mix deps.unlock --check-unused` finds no unused entries. |
| Build | `:xref` | Default | The compile-connected dependency graph has no cycles. |
| Readable | `:credo` | Default | `mix credo --strict` passes the project rules. |
| Readable | `:plumbline_credo` | Default | The `plumbline_credo` rules pass. The first rule allows up to 1,500 lines per file, except files with a first-line `# @generated` header. |
| Tested | `:coverage` | Default | The ordinary ExUnit suite passes and native Mix line coverage meets the threshold, 90% by default. |
| Documented | `:doctor` | Default | The standard policy requires complete module docs, function docs, specs and struct types. |
| Documented | `:package_rules` | Opt in | Module groups, guide navigation and numbered examples meet the [package rules](docs/quality-ladder.md#package-structure-rules). |
| Documented | `:inventory` | Opt in | The selected components, obligations, usage rules and performance suites have the [required records](docs/quality-ladder.md#component-and-usage-rules). |
| Type checked | `:dialyzer` | Default | `mix dialyzer --list-unused-filters` reports no type warnings or unused filters. |
| Independent | `:api` | Contracts in `test/plumbline/` or opt in | The compiled public API matches the reviewed declarations. Each required module has a passing contract test. |
| Independent | `:examples` | Opt in | At least one numbered lesson exists. Every lesson has a passing test tagged `:example`. |
| Independent | `:usage_rules` | Opt in | `usage-rules.md` has a title and a populated section. The Mix package file list includes it. |
| Independent | `:components` | Opt in | Each required component has a unique row, ownership text and a local documentation page in the `components.md` inventory. |
| Independent | `:obligations` | Local behavior files or opt in | Each required ID exists. Every declared obligation and named case has passing evidence. |
| Independent | `:performance` | Opt in | Separate tests tagged `:load` and `:bench` under `test/perf` pass their assertions. |
| Independent | `:ex_dna` | Direct dependency | `mix ex_dna --max-clones 0` finds no duplicate blocks under the project settings. |
| Independent | `:reach` | Direct dependency | `mix reach.check --arch` finds no violations of the configured architecture rules. |

### Independent steps

Run `mix plumbline --only STEP` for `coverage`, `api`, `examples`, `usage_rules`,
`components`, `obligations` or `performance`. Omit the colon. Add `--agent` for
JSON. A focused run leaves the full report unchanged. For ExDNA and Reach,
use the Mix commands in the table.

### Credo rules

The [`plumbline_credo` pack](docs/credo.md#local-rules) runs by default at
Readable. Its first rule, `MaxFileLength`, counts physical lines, including
comments, documentation and blank lines. A final newline adds no line.
A file with 1,500 lines passes. At 1,501 lines or more, the rule reports the
first line over the limit once per file.

```console
lib/parser.ex:1501 File has 1842 lines (limit 1500, 342 over). Review module responsibilities before splitting the file.
```

The `credo` step runs the project configuration. The `plumbline_credo` step
runs the local rules and selected rules from direct dependencies in a single
strict command. Six optional packages supply [28 rules](docs/credo.md).
Each step has its own result and switch in `.plumbline.exs`.

- `[credo: false]` disables only the project check. Readable requires strict project Credo.
- `[plumbline_credo: false]` disables the Plumbline check, including dependency rules.
- `[plumbline_credo: [packages: [ex_slop: false]]]` skips one package.
  Use `true` to require its rules even without automatic detection.
- Use `rules:` to add compiled check modules and `exclude:` to omit individual
  selected rules. Disable the step to omit the last rule.

A failure in either enabled step prevents Readable.

### Check optional tools

A direct dependency activates its matching key in the current Mix environment.
Set that key to `false` to disable it or `true` to require it even if the
dependency is removed. See [how to override defaults](#override-defaults).

- **ExUnit and StreamData** run through `:coverage`. StreamData properties
  count as tests. Installing StreamData alone does not require any properties.
- **Benchee** can supply measurements to a `:bench` test under `:performance`.
  The test must assert the limit. A separate `:load` test is required.
- **ExCoveralls** can export reports for other tools. Native Mix supplies
  the single coverage result for the ladder.

## Configure a package

### Run six independent steps

After the five cumulative standards, Plumbline reports six independent
results. Each enabled step must pass. Add this selection to `.plumbline.exs`
to select the same six steps as Tune. Replace the module names and obligation IDs for
another project.

```elixir
[
  package_rules: true,
  api: [enabled: true, required: ["Tune", "Tune.Program"]],
  examples: true,
  usage_rules: true,
  components: [enabled: true, required: ["Tune", "Tune.Program"]],
  obligations: [enabled: true, required: ["tune.replay.I1", "tune.program.I1"]],
  performance: true
]
```

```console
$ mix plumbline --only examples
examples pass · 58 tests
$ mix plumbline --only examples --agent
{"findings":[],"hint":null,"status":"pass","step":"examples","tests":58}
```

Run `mix plumbline.ci` for a new assessment. Use `mix plumbline --report --agent`
to read the matching report as JSON. Use `--only` with one of the six names
above to run that check now, even if it is off in CI. A focused run leaves
the full report unchanged. See the [pass criteria](docs/quality-ladder.md#independent-steps).

### Check package conventions

`mix plumbline.package_rules` checks module groups, guides and example layout.
The older [inventory settings](docs/quality-ladder.md#component-and-usage-rules)
remain available for static checks under **Documented**.

## Mark a public API

Choose the modules that callers depend on. Give each one a reviewed ExUnit
contract under `test/plumbline/api/`. The `public_api` block marks the declarations
that require review when they change. An agent can change private functions,
move implementation code or replace an internal dependency while the contract
and the behavior tests continue to pass.

### Example with ReqLLM

Callers rely on `ReqLLM.generate_text/3`, `ReqLLM.stream_text/3` and
`ReqLLM.generate_object/4`. A maintainer can capture the entry module once
after installing Plumbline in ReqLLM.

```sh
mix plumbline.api.generate ReqLLM
```

Review `test/plumbline/api/req_llm_test.exs` against the compatibility policy.
The generator reads the current compiled API. It cannot decide which changes
the maintainer intended. This excerpt shows how the default arguments expose
two arities for each call.

```elixir
defmodule Plumbline.Api.ReqLLMTest do
  use Plumbline.APICase, async: true

  public_api ReqLLM do
    @function generate_object: 3
    @function generate_object: 4
    @function generate_text: 2
    @function generate_text: 3
    @function stream_text: 2
    @function stream_text: 3
    # Keep the remaining generated declarations here.
  end
end
```

**Keep the complete generated block.** Plumbline compares the entire visible
module. The excerpt alone would report every omitted declaration as an
addition. Even a compatible addition needs review under this exact comparison.

Keep ReqLLM's existing V1 compatibility inventory and stream tests. The
inventory checks the supported calls across modules. The stream tests check
what callers observe, including event order and completion. A function can
keep the same signature and still return incorrect events.

For example, an agent can change the stream decoder and verify the behavior
offline. Run the declaration test after the ordinary checks pass.

```sh
export REQ_LLM_FIXTURES_MODE=replay REQ_LLM_BILLING_MODE=replay
mix test test/contracts/v1_application_api_test.exs test/contracts/stream_contract_test.exs
mix test test/plumbline/api/req_llm_test.exs
```

If a declaration changes, inspect the diff. Restore the expected API or
request approval for the change. Never regenerate the test to clear a failure.

### Lines to add to the host project

For `README.md` in ReqLLM, after adopting the contract:

```markdown
The public API is defined by our [compatibility policy](guides/compatibility.md)
and checked by [module contracts](test/plumbline/api/) and
[behavior tests](test/contracts/).
```

For `AGENTS.md`:

> Preserve the public API in `test/plumbline/api/` and the behavior in `test/contracts/`. You may refactor internals. Get maintainer approval before changing a public contract or its expected results.

## Current command reference

Use [challenge a proof](guides/contracts.md#challenge-a-proof) to select
modules, recompile macro callers and review surviving changes.

### Capture a public API

Choose one public module at a time. Generate its test once. Review the
declarations and keep the file in version control.

```sh
mix plumbline.api.generate MyPackage
mix test test/plumbline
mix plumbline.ci
mix plumbline --report
mix plumbline.lock
```

For example, `test/plumbline/api/my_package_test.exs` can contain this contract.

```elixir
defmodule Plumbline.Api.MyPackageTest do
  use Plumbline.APICase, async: true

  public_api MyPackage do
    @function lookup: 1
    @spec lookup(String.t(), keyword()) :: {:ok, term()} | :error
  end
end
```

The test checks the compiled module for additions, removals and changed types.
Here, `lookup/1` has no separate spec. The test checks its name and arity.
It checks the full signature of `lookup/2`. Declaration order, union order
and formatting do not affect this comparison. The generator refuses to
overwrite a file. For an intentional change, edit the test and review the diff.

The contract includes all visible arities, spec overloads, macros, public
types, opaque type names and arities, struct fields and required keys, and
callbacks with their optional status. It excludes hidden declarations such as
`@doc false`. The module must have docs and debug information. Referenced
modules need their own tests to protect their type definitions.

Plumbline finds `*_test.exs` files that use `Plumbline.APICase` under
`test/plumbline`. CI runs the `public_api` tests separately with ExUnit in
`MIX_ENV=test`, even with `coverage: false`. It excludes those tests from the
coverage run. A normal `mix test` still runs both groups.

CI and `mix plumbline --only api` require a passing contract in each selected
file. A second contract in one file cannot cover a missing contract in another.
If a candidate file contains a syntax error, fix the reported file and line.
For `api: [enabled: true, required: [...]]`, use the full module names.
Plumbline checks the module that each alias resolves to.

`mix plumbline --report` reports the file count, lock status and last matching check result.
The status `protected · failed` means the approved test files match the lock
and the API check failed. Run `mix test test/plumbline` to inspect the diff.
An API failure blocks CI and proposals at every standard. It leaves the ladder
measurement intact.

See the tests for [Plumbline](https://github.com/agentjido/plumbline/blob/main/test/plumbline/api/plumbline_test.exs),
[Plumbline.Plugin](https://github.com/agentjido/plumbline/blob/main/test/plumbline/api/plumbline/plugin_test.exs) and
[Plumbline.APICase](https://github.com/agentjido/plumbline/blob/main/test/plumbline/api/plumbline/api_case_test.exs).

### Protect an improvement

Keep `test/plumbline/standard.lock` beside the local declaration
`test/plumbline/standard.exs`. The lock records the minimum accepted
standard, the coverage floor and any protected contract digests.

```text
test/plumbline/
├── standard.exs    # Required behavior
├── standard.lock   # Protection for CI
├── api/            # Public API contracts
├── behavior/       # Named case tests
└── fixtures/       # Shared inputs for the cases
```

```sh
mix plumbline.ci            # Measure the current checkout
mix plumbline.lock          # Preview the highest measured standard
mix plumbline.lock --write  # Write test/plumbline/standard.lock for Git review
```

Use `mix plumbline.lock --through readable` to preview a smaller step.
Use `mix plumbline.lock --through readable --write` to write that proposal.
Both commands use the last matching assessment. Each preview leaves files
unchanged. A write takes effect locally at once. Review the file in Git
before adopting it. Repeating the command with the same protection leaves
the file unchanged.

**For an existing root lock**, move `plumbline.lock` to
`test/plumbline/standard.lock` before running Plumbline. If both files
exist, compare them and keep the approved protection at the new path.
Version 1 locks keep their original scope. Preview the version 2 changes
with `mix plumbline.lock`. Existing API tests can stay in place.

A proposal can protect any standard from the approved one through the
measured one. It must improve protection. On a first run, failures above
the measured standard can cause CI to exit 1 and still permit a proposal.
Stale results, a regression, a failed API or behavior contract, or a
failed standalone check block proposals.

For a package that meets `type_checked` with 94.90% coverage, the first
three lines of a proposal are

```text
plumbline 2
through type_checked
coverage 94
```

The remaining lines identify the protections for review.

- A `check` line records the task and a digest of its resolved command,
  environment settings and policy. This includes enabled standalone checks.
- An `obligation` line identifies a required ID. With obligations enabled, a
  `contract` line protects each Covenant declaration and proof file under
  `test/contracts/`. A changed proof requires review even if every test passes.
- The `api` and `behavior` lines protect the groups of files described below.

The first line identifies the file format. The second line names the last
required standard. Starting with `tested`, the lock also protects coverage
in whole percentage points. In this example 94.01% passes and 93.99% fails.
A higher coverage floor or new API or behavior protection can strengthen the same standard.

**Protect the comparison itself.** By default, Plumbline reads the local lock.
To catch a removed or weakened lock, a trusted CI job must supply a separate copy
from the approved base revision.

```sh
PLUMBLINE_BASE_LOCK=/path/to/approved/test/plumbline/standard.lock mix plumbline.ci
```

Use that option after initial adoption. The CI job supplies the base file.
Plumbline does not fetch it from Git. A missing or invalid trusted file fails
the check. The local lock must retain the approved contract digests and meet
or exceed the approved standard and coverage floor.

A proposal includes an `api` line if API tests exist. Its SHA-256
digest covers the relative paths and exact contents of those files. After
approval, adding, editing, moving or deleting an API test fails CI. This also
protects edits that skip a test. Other ExUnit files stay outside the digest.
For a planned API change, a maintainer must review the test diff and the new
digest in `Plumbline.report().api.digest` before updating the trusted baseline.

The `behavior` line protects `test/plumbline/standard.exs` and every file in
`test/plumbline/behavior/` and `test/plumbline/fixtures/`. It excludes the lock itself. Both contracts still
require passing tests. The lock command cannot approve a changed contract.

### Elixir API

Call these functions from a Mix task or from `iex -S mix` in the package root.

```elixir
report = Plumbline.report()       # Read local evidence without running checks
report.state                      # :unmeasured, :stale or :measured
report.measured                   # Last standard met, e.g. :tested, or nil
report.protected                  # Standard in the local lock, e.g. :build, or nil
report.standards                  # Ordered {id, title, issues} rows
report.api.status                 # :none, :unprotected, :protected or :changed
report.api.result                 # :unverified, :passed or :failed
report.behavior.status            # :none, :unprotected, :protected or :changed
report.behavior.result            # :unverified, :passed or :failed
report.observations               # Raw metrics and findings by stable check ID
report.plan                       # The resolved specifications used for this assessment
report.next                       # First action shown by mix plumbline --report
report.suggestions                # All distinct actions in priority order
Plumbline.climb()                 # Preview protection and up to five repairs
Plumbline.climb(limit: 10)        # Preview a larger batch

result = Plumbline.ci()           # Execute the plan and record evidence
result.failures                   # Empty when every required check succeeded
result.advisories                 # Findings above the approved standard
Plumbline.climb(propose: true)    # {:ok, lock_text} or {:error, reason}
Plumbline.climb(propose: :tested) # Request a specific standard
```

The Elixir report keeps the resolved command specifications in memory.
Use `Plumbline.checks()` for simple pairs of arguments and descriptions.
A `Plumbline.review/2` callback sees only arguments and returns a process status.
Use `Plumbline.ci()` to include plugin environments, decoders and lock decisions.
Keep specifications local. Human and agent output omit child environment values.

The `propose:` calls return the proposed text in memory. Only
`mix plumbline.lock --write` writes the file.
Use the same Mix environment locally and in CI. CI runs tests with `MIX_ENV=test`.

### Evidence and stale results

Full runs write version 3 evidence to `cover/plumbline-run.json`. This file
contains a fingerprint, run order and the exit code, metrics and findings for
each check ID. The parent applies the current lock after it reads the results.
A lock-only change can reuse the same observations. CI always runs new checks.
A focused check leaves the full report intact.

The fingerprint covers the project, Mix environment and target, the Elixir,
OTP and Plumbline versions, ordered standards, effective settings, provider
and rule revisions and project files.
The common file set includes `mix.exs`, `mix.lock`, root `.*.exs` and Markdown
files, and files under `config`, `lib`, `priv`, `test`, `guides`, `examples` and
`docs/components`. It also covers the Mix source, include and test paths,
such as a package’s `maintainer/` directory. CI and Tune resolve the inputs
again before accepting results. If files, settings or the lock changed during
the run, repeat the measurement on stable inputs. Plumbline excludes `cover/`, the accepted
lock and generated contract coverage reports.

The formatter adds its literal inputs, exclusions and subdirectories. The
reader does not execute formatter code. Inventory and component checks track
the files linked in `components.md`. A simple `check/0` plugin gets the common
file set. Use [`plan/2`](#declare-inputs-and-results) to declare additional
files, patterns or environment variables. If inputs cannot be determined,
fresh checks can run but saved results stay stale.

After changes to inputs or the evidence format, run `mix plumbline.ci`.
Old, incomplete, invalid and stale results cannot support a proposal.
The full run stores its
coverage total in the same JSON file as the other observations. When the
inputs change, the Elixir report can show `previous_coverage` for reference.
Current `coverage` stays `nil`. Human output marks the old value as `stale`.
Plumbline ignores old `cover/plumbline.txt` files. Keep local results out of Git.

## Add checks

Plumbline uses all six [Credo packages](docs/credo.md) for its own development
and tests. Installing Plumbline alone leaves these extra checks off in the host.

Add only the desired dependencies to the host's `deps/0` list. For example,
these two dependencies enable 15 checks after `mix deps.get`.

```elixir
[
  {:oeditus_credo, "~> 0.12.1", only: [:dev, :test], runtime: false},
  {:ex_slop, "~> 0.4.5", only: [:dev, :test], runtime: false}
]
```

The strict `plumbline_credo` run uses Credo's default file selection.
The regular `credo` pass still uses your
`.credo.exs`, including its file exclusions. A missing rule is a configuration error.

## Add a project plugin

Plumbline scans compiled direct dependencies for [`Plumbline.Plugin`](lib/plumbline/plugin.ex)
once per plan. It reads BEAM attributes without starting applications.
Installed plugins need no registration. To add a module from the project
itself, compile it with `mix compile` in the same environment. Add one line
to `.plumbline.exs` in the project root.

```elixir
[plugins: [MyRepo.Checks.DocLinks]]
```

To supply options, pair the module with a keyword list.

```elixir
[plugins: [{MyRepo.Checks.DocLinks, paths: ["docs/**/*.md"]}]]
```

For a development-only check, you can load the module directly from a
file outside `lib/`. Include that file in the check's inputs.

```elixir
Code.require_file("checks/catalog.exs", __DIR__)
[plugins: [MyRepo.Checks.Catalog]]
```

`plugins: []` adds nothing. The resolver keeps the catalog and discovery order,
then adds new modules in declaration order. An explicit entry for a discovered
module keeps its position and runs once. A top-level override wins for each
option it supplies. For example, this selects only pages under `guides`.

```elixir
[
  {MyRepo.Checks.DocLinks, [paths: ["guides/**/*.md"]]},
  plugins: [{MyRepo.Checks.DocLinks, paths: ["docs/**/*.md"]}]
]
```

The project must supply the plugin and Mix task. Plumbline does not install
dependencies. Duplicate explicit entries, conflicting aliases, unavailable
modules and invalid plans stop the run before the first check. See
[`DocLinks`](#declare-inputs-and-results) for the implementation.

### Require a test suite

Use `Plumbline.Plugins.TestSuite` when a set of tests must run on every
change. Set a positive minimum for each file. Extra passes in one file
cannot cover missing tests in another.

```elixir
[
  plugins: [
    {Plumbline.Plugins.TestSuite,
     minimum: %{
       "test/replay/chat_test.exs" => 4,
       "test/replay/tools_test.exs" => %{"auto" => 2, "strict" => 1}
     },
     include: ["replay"],
     env: [{"FIXTURE_MODE", "replay"}, {"LIVE", nil}]}
  ]
]
```

The tools file must have two passes tagged `@tag scenario: "auto"` and
one tagged `@tag scenario: "strict"`. Each test in that file needs a
string scenario tag. More passes for one scenario cannot replace another.
The result reports passed tests, files and required scenarios.

Use `include` only for tags that the project can run safely. The example
assumes the project implements replay mode. Use nonsecret overrides in
`env`. A `nil` value removes a variable from the child process.

Run `mix plumbline --only Plumbline.Plugins.TestSuite --agent` to inspect
the totals. Every selected test must pass. A skipped or excluded test,
duplicate ID, missing file, incomplete event stream or nonzero exit fails
the step. Use [behavior contracts](guides/contracts.md) when you must also
protect specific scenarios.

## Override defaults

Plumbline evaluates `.plumbline.exs` as Elixir once per plan. Return a keyword
list. Combine the following overrides with `plugins:` as needed.

```elixir
[
  dialyzer: false,
  format: true,
  xref: [max_cycles: 2],
  coverage: [threshold: 95],
  credo: [strict: false],
  plumbline_credo: [exclude: [ExSlop.Check.Readability.StepComment]]
]
```

Use `false` to disable a check or `true` to require it. Settings alone keep
automatic detection. Add `enabled: true` to the settings to require a check.
The host must supply the required dependencies.
`strict: false` leaves strictness to the regular project's config.
The coverage threshold accepts a percentage from 0 to 100. It applies only
to the Plumbline run. Set `coverage: false` to skip the coverage suite when
another CI job handles it. API checks stay active when contracts exist.
A lower setting cannot reduce a requirement in an approved lock.

## Write a plugin

Use one [`Plumbline.Plugin` behaviour](lib/plumbline/plugin.ex). Supply
`check/0` for a simple command, or `plan/2` for a command with
its own inputs, settings, environment or result handling. The resolver
requires at least one of these callbacks. If both exist, it calls only
`plan/2`. Keep planning, decoding and formatting free of side effects.

The plan key sets the check ID. Two plugins can use the same Mix command.
Run `mix plumbline --only MyRepo.Checks.DocLinks` with the configured
module name. Plumbline uses the same command, environment and decoder as
CI and leaves saved evidence unchanged. Add `--agent` for one JSON document
on stdout. Child output goes to stderr. A failed check exits nonzero.

Use the optional `focused(key, spec, agent?)` callback when a check needs
its own diagnostics. It takes precedence over the planned command for a
focused run. It must return `:ok` or raise on failure. The optional
`progress/1` and `detail/1` callbacks provide display text. Checks in a
cumulative standard can also implement `gap/3` and `summary/1`.

### Return a simple command

Existing `check/0` and `check/1` implementations continue to work. Return Mix
arguments as strings and a short description. An optional `check/1` receives
nonempty settings. The project supplies the command in this example.

```elixir
defmodule MyChecks.PublicAPI do
  @moduledoc "Check the project's public exports."
  @behaviour Plumbline.Plugin

  @impl true
  def check, do: {~w(api.check --strict), "Check public exports"}
end
```

An independent check keeps its module name as the ID, even if its command
matches a built-in check. It remains required at every lock level. Use the
module name in a top-level override such as `[{MyChecks.PublicAPI, false}]`.

### Declare inputs and results

The following plugin expects a project task named `mix docs.links`. The task
accepts glob patterns, prints a line such as `Checked 4 files` and exits with
a nonzero status for a broken link. Plumbline runs the task once. The optional
decoder receives the captured output even when the task fails.

```elixir
defmodule MyRepo.Checks.DocLinks do
  @moduledoc "Check local documentation with the project link checker."
  @behaviour Plumbline.Plugin
  alias Plumbline.Contract.{Context, Execution, Observation, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()} | {:error, String.t()}
  def plan(_context, opts) do
    paths = Keyword.validate!(opts, paths: ["docs/**/*.md"])[:paths]

    if is_list(paths) and paths != [] and Enum.all?(paths, &is_binary/1) do
      {:ok,
       %Spec{
         args: ["docs.links" | paths],
         description: "Check documentation links",
         output: :capture,
         inputs: Enum.map(paths, &{:glob, &1}),
         settings: %{paths: paths}
       }}
    else
      {:error, "Expected a nonempty list of path patterns."}
    end
  end

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(_spec, execution) do
    case Regex.run(~r/^Checked (\d+) files$/m, execution.output) do
      [_, count] ->
        findings =
          if execution.exit_code == 0,
            do: [],
            else: [%{message: "Broken link", repair: "Restore the missing link target."}]

        {:ok, %Observation{metrics: %{files: String.to_integer(count)}, findings: findings}}

      nil ->
        {:error, "Missing file count from mix docs.links."}
    end
  end
end
```

- [`Context`](lib/plumbline/contract/context.ex) supplies the project root, Mix
  environment, direct dependency names and project configuration.
- Return `{:ok, spec}`, `{:disabled, reason}` or `{:error, reason}`. A disabled
  automatic selection displays its reason. Explicitly requiring it makes a
  disabled result a configuration error.
- [`Spec`](lib/plumbline/contract/spec.ex) streams output by default. Use
  `output: :capture` for parsing. Use `env: [{"MODE", "strict"}, {"DEBUG", nil}]`
  to set or remove variables in the child. The check cannot choose its own
  ID or standard.
- Use `inputs: :project` for the common files, or list additional inputs such
  as `[{:path, "pages/a[1].md"}, {:glob, "docs/**/*.md"}, {:env, "MODE"}]`.
  A path is literal. Changes to glob membership or file contents invalidate
  saved results. The fingerprint includes the environment values. The report
  does not store those values. Use `inputs: :unknown` for untracked inputs.
- Set `result_file: {"MY_RESULT", :required}` or use `:optional`. The runner
  passes a unique path in the named variable, reads the contents and removes
  the file after the run. [`Execution`](lib/plumbline/contract/execution.ex)
  contains the exit code, captured output and file contents when present.
- [`Observation`](lib/plumbline/contract/observation.ex) accepts numeric metrics
  and findings. Each finding needs a message. It can include a rule, file,
  line and repair. Keep sensitive values out of findings. A decoder cannot
  clear a process failure. An invalid observation, missing required file or
  decoder error fails the check.

To extend an existing command, add `plan/2` to the same module. Return a
`Spec` and move option validation into `plan/2`. Add `decode/2` only when the
exit code alone cannot describe the result.

### Add project rules

Run `mix compile` first for project rules. Add compiled Credo check modules to the `plumbline_credo` step in
`.plumbline.exs`. The plugin removes duplicates and validates each selected rule.

```elixir
[plumbline_credo: [rules: [Credo.Check.Warning.IoInspect]]]
```

A separate plugin that calls `mix credo` keeps its own ID. To add a rule
to Plumbline itself, use the [local rule procedure](docs/credo.md#add-a-local-rule).
