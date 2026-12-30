# Getting started

Plumbline runs the quality checks of an Elixir package. It reports the first gap to repair.

## Install

Use Elixir 1.18 or later in the 1.x series. To test this checkout,
add a local dependency to `deps/0` in a neighboring project’s `mix.exs`.

```elixir
{:plumbline, path: "../plumbline", only: [:dev, :test], runtime: false}
```

For an existing project, see [Migrate from 1.0.0-rc.3](overview.md#migrate-from-100-rc3).

If the project already lists Credo, Doctor or Dialyxir, check each
dependency's `:only` option. Mix rejects a dev-only declaration when
Plumbline needs the same dependency in test. In that case, change
`only: :dev` to `only: [:dev, :test]`. Keep the existing version requirement.

Get the dependency and compile the project.

```sh
mix deps.get
mix compile
```

## Test Plumbline itself

Contributors need Lean and Lake for the test dependency `lynx`. Consumers
of Plumbline do not need them. Install Elan and run these commands from
the repository root. The `lean-toolchain` file selects Lean 4.36.0.

```sh
. "$HOME/.elan/env"
lean --version
lake --version
mix deps.get
mix test test/laws
mix test
```

The first test build compiles Lynx with Lake before ExUnit selects tests.
Excluding the `laws` tag does not remove this build requirement.

The law modules use two ExUnit groups, `:lynx_a` and `:lynx_b`. Each group
runs one module at a time. Put new law modules in one of these groups to
keep at most two law modules running alongside other async tests. CI sets
`LYNX_JOBS=2` and `LEAN_NUM_THREADS=2` for each runner. The standard
job sets `LYNX_CACHE=0` to verify all proofs. To repeat them locally,
run `LYNX_CACHE=0 mix test test/laws`.

The shared Dialyzer job and the standard job set `PLUMBLINE_PLT_DIR` to
`priv/plts` so they can reuse the same dependency table. Both jobs still
run Dialyzer. If the table is missing, Dialyzer builds it. Leave this
variable unset locally to use the default Mix build directory.

## Select checks

Run both commands from the project root. Each command reads the same
standard. The [assessment exit status](ci-and-locks.md) is 0 for a pass
and 1 for a failure. A completed climb exits 0 in both cases.

```sh
mix plumbline --agent
mix plumbline.climb --agent --limit 1
```

`mix plumbline` always runs the checks and saves the full report, including
failures. Climb reuses that report when the local inputs and standard match.
Missing, unreadable or stale evidence causes a new assessment. The inputs
include every root file, the source and test directories, `.github`, the
Elixir and OTP versions, `PATH`, the locale and variables that start with
`MIX_`, `ERL_`, `ELIXIR_`, `HEX_`, `REBAR`, `ASDF_`, `MISE_`, `ELAN` or
`LEAN`. Use `mix plumbline.climb --fresh` to repeat the checks after any
other tool or environment change, such as a variable or data directory
your tests read. The limit affects only the list of repairs in the output.

Use `--compact` on either command for JSON without the `checks` array.
The `breakdown` separates `required` and `reviews`. Each reports
`met`, `drift`, `skipped`, `unknown` and `total`. An unmeasured review counts as unknown.
The overall `passed` flag accounts for accepted exceptions.

Progress goes to stderr. During a suite, ExUnit reports the elapsed time,
completed and failed counts, and the oldest active test location every
10 seconds. Other long checks report elapsed time every 30 seconds.
Climb tells you when it reuses a report or needs a new assessment.
Use `--no-progress` to silence these messages.

Focused coverage uses the full standard's test tags and example paths.
It keeps `project`, `passed`, `summary` and `gaps`. Each gap includes
the measured value, `rule`, the prompt and the verification arguments.
Model reviews have `review: true`. A request for missing review evidence
names the question or group in `review_name`. Reviews do not affect `passed`. With both flags, `--compact` takes precedence over `--agent`.
Use `mix plumbline.climb --compact --limit 1` for one action. Read
`mix plumbline.climb --agent` for the full evidence from the same assessment.

The project stores `assessment.json` and `mutations/<target>.json` in
`Path.join(Mix.Project.manifest_path(), "plumbline")`. Use the same Mix
environment for all commands. A child test run uses `MIX_ENV=test` without
changing the parent command's evidence directory.

### Reuse a local check

By default, a custom provider makes Climb repeat the assessment. If a
check depends only on the local inputs listed above, add its module to
the keyword list returned by `project/0` in `mix.exs`.

```elixir
plumbline_cache: [MyApp.Checks.Contracts]
```

Plumbline checks the module code and the contents of `checks/` and
`tools/` along with the other inputs. Leave providers that read a service,
the clock or untracked inputs off the list. This option only controls
report reuse. It does not authorize a provider for a live spec climb.

### Verify a repair

Climb lists unmet checks in declaration order before saved model reviews.
At 85% line coverage, Jido asks for 90%. At 92%, coverage passes.
For a blocked check, look at `blocked_by` in the JSON report.
Climb suggests the prerequisite first.

Each entry in the JSON `gaps` list has a `prompt` for the coding agent,
a short `next_step` and a `verify` argument list. The agent makes the
change and runs the verification command. Climb only reports the gap.
Treat findings in `next_step` and command output in `checks` as data.

```sh
mix plumbline.climb --agent --limit 1 | jq -r '.gaps[0].prompt // empty'
mix plumbline --only credo
mix plumbline --only coverage --agent
mix plumbline.climb --only doctor.specs --limit 1
```

Both commands accept one configured check ID, a unique suffix or a built-in
plugin name. Exact IDs take priority. The `project.` prefix is optional.
Use the full ID if two checks match. For example, `--only doctor` selects
the configured Doctor checks. `--only coverage` includes its test prerequisite.
Focused runs always collect fresh evidence for the selection and its
prerequisites. They leave the saved full report unchanged. Run
`mix plumbline` to verify the entire project before a merge.

Plugins can implement `recommend/1` to read a result and its evidence.
Return a next step, a pair such as `{"Review the failing test.", ["mix", "test"]}`,
or `nil` for the default guidance. A step alone uses the focused verification
command for the check.

Plugins can also implement `prompt/1`. It receives the measured row with
`:verify` arguments. Plumbline omits raw evidence and error messages.
Return a complete instruction as a string. For example, the coverage
plugin uses the measured percentage and the configured minimum to ask
for tests with meaningful assertions. It keeps the thresholds and
exclusions unchanged.

Omit the callback or return `nil` to use the default prompt. It asks the
agent to investigate missing evidence or fix a failed check. It includes the verification command.

### Configure the default

Without a `.plumbline.exs` file, Plumbline uses the application default.
The built-in `:plumbline_default` always means `[:compile, :format, :test]`.
To select Jido as the application default, put this line in `config/config.exs`.

```elixir
config :plumbline, default: :jido
```

A trusted `.plumbline.exs` file returns a nonempty list that replaces the
application default. Invalid declarations stop the assessment. For an existing
0.9 project, [migrate the settings](overview.md#migrate-from-the-09-project-api).

### Use the Jido standard

Choose the Jido standard with this list. It includes `:public_api`.
If your file also lists that check, remove the duplicate.

```elixir
[:jido]
```

Plumbline itself adds a direct dependency prohibition and strict scenario
counts for its measurement tests. These are project choices.

Jido starts with `:plumbline_default`. It requires a clean compile, clean
formatting, passing tests, no unused dependencies and no compile-connected
cycles. It also requires strict project Credo, Dialyzer with no unused filters,
and the following measurements.

| Measurement | Minimum |
| --- | ---: |
| Line coverage outside `test/support/` | 90% |
| Public function documentation in public modules | 90% |
| Function typespecs in public and hidden modules | 90% |
| Module documentation, struct types and exception documentation | 100% |

Jido requires ExDoc groups for public modules, listed and grouped guides,
valid example layout, published usage rules and public API contracts without
drift. If `.reach.exs` exists, Jido requires `mix reach.check --arch` to pass.

Jido uses the same ExUnit run for coverage and [behavior contracts](#share-test-evidence).
Every test with a named `requirement` or a `feature` and `scenario` must run
and pass. Jido also requires a passing test for each Gherkin scenario under
`features/` or `test/`, and for each numbered lesson under `examples/`.
Packages without numbered lessons have no lesson requirement.

To keep a named requirement visible even if someone deletes its test,
declare it separately in `.plumbline.exs`.

```elixir
[:jido, {:behavior, requirements: ["empty cart"]}]
```

Select [mutation testing](#test-a-mutation) or [consumer evaluations](#test-a-consumer-task)
explicitly. Neither is part of `:jido`. Their commands work without a declaration.
Performance budgets and remote checks require explicit configuration.

To require additional checks, select them in the standard.

```elixir
[:jido, :plumbline_credo, :ex_dna, {:inventory, only: [:components, :load, :bench]}]
```

Add `:reach` or `:ex_dna` as dependencies when you use their Mix tasks.
The test suite runs once with coverage. One Doctor report supplies all
its measurements.

To require higher percentages and make mutation evidence mandatory, use this list.

```elixir
[{:jido, coverage: 95, docs: 100, specs: 100}, :mutation]
```

The percentage options accept values from 90 through 100. Jido does not
start a mutation run or request remote data. Use an explicit declaration
to change the cycle limit or add GitHub reads.

```elixir
[{:jido, max_cycles: 2}, {:github, repo: "agentjido/jido_ai"}]
```

### Select individual checks

Use `:only` to select checks in order. Omit it to select all checks from
that plugin. Each name must occur once in a nonempty selection. For example,
this list checks the documentation and usage rules without requiring
numbered lessons, a component inventory or performance tests.

```elixir
[
  :plumbline_default,
  {:doctor, only: [:specs, :struct_types]},
  {:package_rules, only: [:module_groups, :guides, :navigation]},
  {:inventory, only: [:usage_rules]}
]
```

| Plugin | Names for `:only` |
| --- | --- |
| `:doctor` | `:module_docs`, `:function_docs`, `:specs`, `:struct_types`, `:exception_docs` |
| `:package_rules` | `:module_groups`, `:guides`, `:navigation`, `:examples`, `:lessons` |
| `:inventory` | `:components`, `:usage_rules`, `:load`, `:bench` |

Doctor and ExDoc module groups check compiled modules whose source files
ship in the package. Both use `package[:files]` and `package[:exclude_patterns]`
from `mix.exs`. Without a file list, they use the Hex defaults. For example,
compiling `examples/` and `test/support/` for tests does not add those modules
to either check unless you package them. If no compiled module matches,
the result is unknown. Coverage and example checks keep their own scope.

The standalone Doctor checks require 100%. Doctor excludes modules with
`@moduledoc false` from module, function and exception documentation totals.
An absent `@moduledoc` still counts as missing documentation. Doctor checks
typespecs and struct types in both public and hidden modules. Each list of
findings shows public modules first. Use `.doctor.exs` for project exclusions.

Run `:compile` before checking module groups. The guides check
compares local files with ExDoc extras. Navigation checks the groups for
listed guides. The examples check looks for misplaced scripts and a missing
`examples/README.md`. The lessons check looks for matching number prefixes,
a documented test command and a test file.

Add a `## Components` section to `README.md`. Put a link to a local Markdown
page and an owner in the first two columns of each row.

```markdown
## Components

| Component | Owner |
| --- | --- |
| [Core](docs/core.md) | Maintainers |
```

To require a specific row, use
`[inventory: [only: [:components], components: ["Core"]]]`.
The check reads only this README section. If a root `components.md` still
holds the table, the check asks you to move it into the README.

Include
`usage-rules.md` in the package file list. Give it a title and a section
with content. Put tests tagged `:load` or `:bench` under `test/perf/`.
Benchmark scripts can also use `test/bench/**/*_bench.exs`. Inventory
checks inspect the files without running them.

The remaining checks can run independently. Select `:credo` for the project
rules, `:plumbline_credo` for the curated rules, `:dialyzer` for type analysis,
`:ex_dna` for duplicate blocks or `:reach` for configured boundaries.

For a custom standard, group checks under local names. Each group keeps
its declaration order. Built-in names are reserved.

```elixir
[build: [:compile, :format], suite: [:test]]
```

A reusable module can return the same declarations from `checks/1`.
Pass the module alone for empty options or pair it with a keyword list.

```elixir
defmodule MyTeam do
  def checks(opts), do: [:plumbline_default, {:xref, opts}]
end

[{MyTeam, max_cycles: 1}]
```

## Declare prerequisites

List checks in execution order. A plugin can declare a dependency by
check ID with `requires`. For example, this standard checks compilation
before it runs Dialyzer.

```elixir
alias Plumbline.Plugins.Mix.Dialyzer

[:compile, %{Dialyzer.check() | requires: ["compile"]}]
```

Plumbline checks the entire list before it starts a command, including
when you use `--only`. Each prerequisite must appear earlier in the same
standard. A nested check uses a path such as `build.compile`. All listed
prerequisites must be `met`. Otherwise, the dependent check stays in the
report as `unknown` with the IDs that blocked it. Independent checks continue.

The `:public_api` and `package_rules.module_groups` checks need compiled
modules. If you omit `:compile`, Plumbline adds it before the first of
these checks in the branch. If you declare it, put it first. A focused
run compiles the current source before it inspects exports.

## Forbid direct dependencies

Use `[:jido, dependencies: [forbid: [:covenant]]]` to reject a direct
dependency on Covenant. Run `mix plumbline --only dependencies` to check
the declarations that `mix.exs` returns in the current Mix environment.
This includes optional entries and entries with an `:only` option.
It does not inspect transitive dependencies or runtime calls.

## Check isolation and compare fixed seeds

Select each option independently in `.plumbline.exs`. Each selected
check is required. Plain `[:jido]` omits all three.

```elixir
[
  jido: [test_hygiene: true],
  test_evidence: [
    isolation: true,
    reliability: [seeds: [17, 41, 83]]
  ]
]
```

In this example, `mix plumbline` runs the normal suite once for tests,
coverage and isolation. It runs three additional suites for reliability.
Omit `reliability` to avoid repeat runs.

| Command | What it does |
| --- | --- |
| `mix plumbline --only plumbline_credo` | Check for global writes in explicit async cases, sleeps, liveness checks and direct OTP starts. |
| `mix plumbline --only test_isolation` | Run the normal tests once and check cleanup in watched tests. |
| `mix plumbline --only test_reliability` | Run one suite per configured seed. |
| `mix plumbline --only test_evidence --agent` | Run the configured isolation and reliability checks and show their evidence as JSON. |

The test hygiene check uses three local rules and omits the two
overlapping LexCredo rules. Review intentional delays and process tests.

### Check cleanup in serial tests

For isolation, register one application key at the start of a serial test
or in its first setup callback.

```elixir
setup context do
  Plumbline.Plugins.TestEvidence.watch(context, :shop, :currency)
end
```

The observation runs after cleanup callbacks that you register later.
It counts surviving direct children and checks whether the key changed.
It ignores shared processes, grandchildren and ETS tables. Other writers
can affect this key. Use non-parameterized cases. The helper registers
no callback when isolation is off.

The normal test check must pass before Plumbline reports isolation.
Unwatched tests remain in the normal suite. No observations, duplicate
observations or incomplete cleanup give `unknown`.

### Compare test outcomes

Reliability requires at least two distinct nonnegative seeds. Each seed
runs in a separate test VM. To limit only these runs to complete files, use
`reliability: [seeds: [17, 41], files: ["test/cart_test.exs"]]`.
No cleanup helper is necessary.

A change between pass and fail gives `drift`. Use the reported seeds to
investigate order dependence. Consistent failures remain the responsibility
of the normal test check. Missing, skipped, excluded or invalid cases and
mismatched seeds or case identities give `unknown`. The plugin compares
only results from the current assessment.

## Share test evidence

Coverage, `:test_suite`, `:behavior` and `:examples` require `:test`.
Plumbline adds the test check to the same branch if you omit it. If you
list `:test` yourself, put it before these checks. A focused
run such as `mix plumbline --only behavior` includes that check. ExUnit
runs once. If the command fails, the assessment fails even when the
selected cases pass.

Use `--only examples` for configured lesson tests and `--only package_rules.examples`
for the package layout check.

The test evidence in `--agent` includes
the module, test name, file, line, scalar tags, outcome and duration in
microseconds. Keep secrets out of tags. A missing or incomplete report
cannot establish a pass. Each named selection needs its minimum number
of passes. Every matching test must pass, including tests that the
project would otherwise skip or exclude.

For example, put the following list in `.plumbline.exs`.

```elixir
[
  :plumbline_default,
  Plumbline.Plugins.Mix.Test.coverage(90),
  {:test_suite, totals: [file: "test/cart_test.exs", tag: :cart, min: 2]},
  {:behavior, requirements: ["empty cart"], features: ["features/cart.feature"]}
]
```

Use `scenario: "adds an item"` or `tags: [feature: "Cart"]` to select
more specific cases. A named suite combines all its filters.

Use `files: ["test/cart_test.exs", "test/replay_test.exs"]` instead of
`file:` to require the minimum **in each file**. Tags and scenario names
filter the cases in each file. To run tests that a project excludes by
tag, add `include: [:replay]` to the selection. Plumbline passes each
included tag once to the shared ExUnit run. This can also enable other
tests with that tag. Lesson checks include the `:example` tag.

For strict scenario coverage, give each named scenario a minimum.

```elixir
[
  :plumbline_default,
  test_suite: [cart: [file: "test/cart_test.exs", scenarios: %{"add" => 2, "remove" => 1}]]
]
```

Every test in the file must pass and have a nonempty scenario name,
such as `@tag scenario: "add"`. Other named scenarios are allowed.
With `:files`, each file must meet every minimum. You can use `:include`
to enable excluded tests. Omit case filters such as `:tag`, `:tags` and
`:scenario` so that the check covers the whole file.

The coverage report ranks files by missed lines and lists uncovered ranges.
The total and the file list exclude modules compiled from `test/support/`.
Plumbline also applies the module names and regular expressions in the
project's `test_coverage[:ignore_modules]`. Other test paths still count.
Climb shows how many more lines the configured minimum needs.

Write the following feature in `features/cart.feature`.

```gherkin
Feature: Cart
  Scenario: adds an item
    Given an empty cart
    When I add an item that costs 4
    Then the total is 4
```

Link the requirement and scenario to tests in `test/cart_test.exs`.

```elixir
defmodule CartTest do
  use Plumbline.BehaviorCase, async: true
  @moduletag :cart

  requirement "empty cart" do
    assert Cart.total([]) == 0
  end

  scenario "Cart", "adds an item" do
    assert Cart.total([4]) == 4
  end
end
```

Ordinary ExUnit tests can use the same `@tag requirement: "empty cart"`
or `@tag feature: "Cart", scenario: "adds an item"` values. Matching uses
exact titles. Review the assertions when steps change. Plumbline reads
English Feature and Scenario headings with Given, When, Then, And and
But steps. It does not execute step text or expand Scenario Outlines.
With `:behavior` alone, Plumbline reads `.feature` files under `features/`
and `test/`.

Select `:examples` to require passing ExUnit cases for each numbered
lesson under `examples/01_topic/01_01_lesson/` and its matching path in
`test/examples/`. Each lesson needs at least one test. Each discovered
`*_test.exs` file needs a result. Use `:package_rules` for layout alone.

A lesson that needs hardware or an operating system your CI lacks can opt
out by platform. Name its directory, the platforms where it cannot run and
the reason. Declare `:examples` after `:jido` or `:test`:

```elixir
[
  :jido,
  {:examples,
   skip: %{
     "examples/04_sandboxes/04_07_run_on_apple_container" => [
       on: [:linux, :windows],
       reason: "Needs macOS on Apple silicon with the container CLI"
     ]
   }}
]
```

Platforms are `:linux`, `:macos` and `:windows`. On a listed platform,
Plumbline does not run that lesson's tests under `examples/`. The report
shows the lesson as skipped with its reason. It never counts as met and
never appears as a gap, and it does not fail the assessment. On other
platforms the lesson remains a requirement. Plumbline rejects a skip for a
directory that is not a numbered lesson, so remove the entry when you
remove the lesson.

The Credo checks report the finding count in `actual`, the process result
in `exit_code`, and individual locations and counts by rule in
`evidence.findings` and `evidence.rules`.

### Measure load tests and benchmarks

Keep expensive tests out of routine runs with
`ExUnit.start(exclude: [:load, :bench])`. Tag the tests with `@tag :load`
or `@tag :bench`. Use separate tests for each workload. A test with both
tags cannot supply a timing. Select the maximum duration of a single passing test in
milliseconds with `[performance: [load: 1000, bench: 50]]`.

```sh
mix test --only load --formatter ExUnit.CLIFormatter --formatter Plumbline.Performance
mix test --only bench --formatter ExUnit.CLIFormatter --formatter Plumbline.Performance
mix plumbline --only performance
```

The formatter writes timings to the project's shared Mix manifest so
the development and test environments can use the same data. Rerun the
native commands after changes to project inputs. Missing, skipped, failed
or stale runs cannot meet a time limit. The metric is the elapsed
ExUnit case time. A benchmark script alone supplies inventory evidence.

## Read remote evidence

Remote checks are opt-in. Climb reads them again on each full assessment.
For a local run, select only local checks.

```elixir
[
  :plumbline_default,
  {:github, repo: "owner/project", only: [:repo, :actions, :ci, :branch]},
  {:http, name: :health, url: "https://example.org/health", status: 200,
   latency_ms: 500, headers: [{"content-type", "application/json"}],
   json: [{"service.ready", true}]}
]
```

GitHub uses read-only `gh api` requests. Without `:only`, the three basic
checks cover merged branch deletion, squash merges and branch protection.
Use `only: :all` or select groups in order.

| Group | Evidence |
| --- | --- |
| `:repo` | Identity, merge settings, description, license, issues, HexDocs and topic |
| `:actions` | Token permissions, approvals, pinned actions and fork policy |
| `:ci` | Events, gate, dependency install, standard and checks at the branch head |
| `:branch` | Classic protection, active rules, owner review, force pushes and deletion |
| `:release` | Tag and Mix version, workflow checks, publish environment and tag rules |
| `:security` | Scanning, reporting, updates, policy file and alerts |
| `:access` | Write keys, outside collaborators, repository runners and hooks |

See [GitHub settings](github.md) for options and the optional YAML parser.
A missing permission or field can leave some results unknown. Other
readings stay available.

Each HTTP declaration reads one URL with GET or `method: :head`. Use a
distinct name per endpoint. Defaults are a 5000 ms deadline for the whole
request and a 1 MiB body limit. Retries and redirects are off. Use lowercase
header names and dot paths for scalar JSON fields. A non-success status
is a measurement. A failed connection supplies no facts. Invalid JSON
affects only the body checks. Keep secrets out of URLs and selected fields.

## Review the public API

Keep the contract in an ordinary `test/**/*_test.exs` file. Declare each module
once at the top level of the case. Use fully qualified names. The plugin reads
these declarations without running the test bodies.

```elixir
defmodule ExampleTest do
  use Plumbline.APICase, async: true

  public_api Plumbline do
    @deny :hidden
    @deny assess: 1
    @function assess: 2
    @spec assess(Plumbline.Standard.t(), map(), keyword()) :: Plumbline.Assessment.t()
  end

  internal Plumbline.API
end
```

A spec includes the export at its arity. Use `@function` or `@macro` for
each additional arity. For example, the default argument on `assess/3`
also exports `assess/2`. Removing that default fails the contract.
The check also compares struct fields, types, callbacks and optional
callbacks. Use ordinary tests for behavior, guards and default values.

The declaration comparison skips hidden members. An `internal` module must
exist and have `@moduledoc false`. Both `@doc false` and `@moduledoc false`
leave exports callable. Use `defp` or `defmacrop` for private helpers.

Use `@deny assess: 1` to reject an exported function or macro at one arity.
Use `@deny debug: :all` for every arity, including those from default
arguments. These rules also check hidden exports. A violation fails the
ExUnit contract and appears in `public_api.changed`. A contract cannot
both declare and deny the same name and arity.

Use `@deny :hidden` on a module that must expose only its reviewed public API.
This rejects hidden functions and macros, including those hidden by
`@impl true` or a leading underscore. It skips generated struct helpers.
An export that matches two deny rules produces one finding.
Omit this rule on modules that need hidden callback implementations.

Run `mix test --only plumbline_api` for the declared contracts. Enable
`:public_api` to check all compiled Elixir modules in this project. For a
smaller scope, use `[:compile, {:public_api, modules: [Plumbline]}]`.

Review `public_api.changed` for added and removed declarations or changes
in visibility. Review `public_api.missing` for public modules without contracts.
Run `mix plumbline.climb --limit 1` to see the first finding. An invalid
contract gives an unknown result with the test file and line number.
For an intentional change, review the test diff with the implementation.

## Preview a reviewed feature

Start in the Plumbline source checkout. Run the first example directly,
then preview its feature.

```sh
mix test test/plumbline/contracts/assessment/scenario_apply_the_configured_minimum_test.exs
mix plumbline.llm --climb --spec assessment
```

The first scenario applies two standards to one reading. Coverage of 90%
passes a 90% minimum. Raising the minimum to 95% gives a five-point gap.
The preview runs the local project checks in the checkout. It lists
the selected scenarios and their results. It starts no coding process.
Add `--agent` for the JSON report and read `spec.scenarios`. Try `--spec climb`,
`--spec ratchet`, `--spec prompts` or `--spec verification` for the other specifications.

If the standard includes unlisted custom providers or remote providers, the preview runs
only the local behavior checks and their prerequisites. In this case
`project_passed` is `null`, `passed` is false and `unassessed` lists the
omitted check IDs. Use `scope_passed` for the selected feature. Live
editing requires a full standard of local checks.

### Add a spec to another package

Place the Markdown in `test/plumbline/specs/NAME.md` and the approved
Gherkin in `test/plumbline/features/NAME.feature`. Bind the feature to the
exact Markdown bytes with a comment `# plumbline-spec-sha256: HEX` using
lowercase SHA-256. Declare the feature in the behavior plugin and enable
the test check. Put one reviewed scenario and its independent ExUnit tests
in each file under `test/plumbline/contracts/NAME/`. Match both titles exactly.

- For existing behavior, use `scenario_<title>_test.exs`. Convert the scenario
  title to lowercase and replace each run of characters outside
  `a–z` and `0–9` with one underscore. Trim leading and trailing underscores. For example,
  “Match the exact approval” uses `scenario_match_the_exact_approval_test.exs`.
- For pending work, use `01.exs`, `02.exs` and so on in feature order.
  The verifier activates each file as `01_test.exs`, `02_test.exs` and so on
  in a copy. These active names also work for existing tests.

Use only one file per scenario. Plumbline's first assessment test uses this declaration.

```elixir
use Plumbline.BehaviorCase, async: true
alias Plumbline.{Check, Standard}

scenario "Package assessment", "Apply the configured minimum" do
  assess = fn minimum ->
    standard = Standard.new!("package", [Check.new!(:required, "coverage", min: minimum)])
    Plumbline.assess(standard, %{"coverage" => 90})
  end

  current = assess.(90)
  assert Plumbline.passed?(current)
  assert Plumbline.met?(current)
  assert [%{status: :met, actual: 90, rule: %{min: 90}}] = current.results
  assert Plumbline.climb(current) == []

  stricter = assess.(95)
  refute Plumbline.passed?(stricter)
  refute Plumbline.met?(stricter)
  assert [%{status: :drift, actual: 90, rule: %{min: 95}, gap: 5}] = Plumbline.climb(stricter)
end
```

The Jido standard discovers the feature and requires a passing test for
each scenario. With the default checks, use `[:plumbline_default, :behavior]`.
Run `mix plumbline --only behavior` to check the declared behavior together.
After a change to the Markdown, review the feature and tests before you
update the digest. You can read it with `shasum -a 256 test/plumbline/specs/NAME.md`.

### Check what an assertion proves

The assessment spec says a reading expires at its stated time. A function
that rejects every dated reading would pass a test that checks only the
expiry instant. Use the same 100% reading at three times. One second
before expiry, both checks must pass. At expiry and one second later,
both must be unknown and CI must fail.

Run `mix plumbline.llm assessment_alignment` in this checkout to preview
the review question and numbered sources offline. The reviewer must
trace each rule to an example, an assertion and the relevant code.
For a gap, ask for a concrete wrong outcome and a test that can detect it.
Reproduce the claim independently. A matching quote establishes only
that the cited line exists.

For your own package, select the spec, feature, reviewed tests and source
in the question's `context.json`. See [Review a question](#review-a-question).
The review is advisory. A maintainer decides how to resolve a conflict
between a rule and a test before a writer changes the implementation.

### Check a scenario with a counterexample

Write down one specific mistake a test should catch. In this checkout,
`test/plumbline/counterexamples/expiry.json` changes the expiration boundary.

```json
{
  "scenario": "Reject an expired reading",
  "file": "lib/plumbline/result.ex",
  "before": "DateTime.compare(at, expiry) != :lt",
  "after": "DateTime.compare(at, expiry) == :gt"
}
```

```sh
mix plumbline.mutate --spec assessment --counterexample test/plumbline/counterexamples/expiry.json --agent
```

Review the replacement first. It runs with your permissions in temporary
copies. The scenario title must match one reviewed test. The literal
`before` text must occur once in the selected library file. Plumbline
runs the original, the replacement and the original again. Both original
runs must pass with the same cases. Only a failed assertion in the named
scenario or a helper it calls counts as `detected`. A failure in `setup`
or `on_exit` gives an error. A `survived` result exits 1. Check that the
change really violates the rule before you strengthen the test. A failed
build or unrelated failure gives an error. This command makes no model
calls and leaves the saved mutation assessment unchanged.

### Select writer files and local checks

Optionally add `test/plumbline/specs/NAME.json` beside `NAME.md`.
For example, a project with two local checks can use this file.

```json
{
  "writer": ["lib/cart.ex", "lib/cart/total.ex", "test/support/cart.ex"],
  "verify": ["checks", "examples", "guides"],
  "local_providers": ["Cart.Checks.Components", "Cart.Checks.Export"]
}
```

- `writer` selects existing Elixir files in `lib/` and `test/support/`.
  Select at least one library file. Only the listed library files can
  change. Guidance and all reviewed tests for the feature stay in the prompt.
  Omit this key to use all library and support source files and permit
  new library files. Check `next.context`, `next.allowed` and
  `next.input_bytes` in a preview with a pending scenario.
- `verify` adds top-level files and directories to the verification copy.
  Include the scripts and data your checks need, including documentation.
  Use exact names. Links and parent paths are invalid. The verifier keeps
  all library files, tests and project configuration. Extra verifier files
  stay out of the writer prompt.
- `local_providers` names trusted custom plugin modules from the standard.
  Read their code first. Only name offline checks. A preview runs with the
  host's permissions. When you select providers, Plumbline starts a fresh
  VM for each assessment. The callbacks read the version under test.
  Commands use their declared Mix environment.
  Built-in HTTP, GitHub and performance checks cannot opt in.

For a direct dependency such as `path: "../plumbline"`, the verification
copy keeps the relative path to the sibling package. The writer receives
no dependency files. The saved source in `accepted/` still needs the original
dependency layout if you run Mix there.

Compare the full preview and the saved `baseline.json` from the copy.
If a requirement fails only in the copy, check the input list first.

### Run a bounded Codex climb

This experimental mode needs macOS with `sandbox-exec`, a trusted Mix project,
a local standard and a signed-in native Codex CLI. Set `CODEX_BIN` to the
absolute path of the native executable. A shell shim that needs Node or
a version manager on `PATH` will not work. Build the locked dependencies
with `MIX_ENV=test mix compile` first. Use a new directory outside the
project. Its parent must exist.

Review the offline preview before you authorize a run. The prompt includes
the specification, feature, project guidance, and by default `lib/**/*.ex`, Elixir files
under `test/support/` and **all** reviewed contract files for this feature,
including later scenarios. It can also include failed assertions. Remove
secrets first. The guidance limit is 100,000 bytes. The complete input
limit is 262,144 bytes. A live attempt sends this input to OpenAI and can
use paid quota. The first run may install the pinned Jido Harness in
a separate VM.

```sh
mix plumbline.llm --climb --spec NAME
mix plumbline.llm --climb --spec NAME --provider codex --live ../run-1 --limit 2 --agent
```

Each writer attempt uses one unit of `--limit` (default one). Codex receives
the prompt on stdin in a temporary directory with shell tools disabled.
The writer proposes the smallest implementation change for the selected
rule. For a conflict or unclear rule, it can return an empty file list.
Plumbline stops with `no_proposal` and keeps the last accepted copy.
Plumbline validates the structured reply and writes up to 64 replacement
files under `lib/` in a candidate copy. Directory and file names can
contain letters, digits and underscores. Files must end in `.ex`.
Plumbline runs the focused test and a full assessment in disposable
copies. Verification can write build and test data there and use loopback
connections for Mix. Use a disposable machine for untrusted code. The
sandbox does not isolate local services or guarantee test integrity
against malicious code.

Plumbline accepts a change only if the scenario passes and all previous
required passes and test cases still pass. A retry starts from the last
accepted copy with feedback. For a failed comparison, `left` and `right`
follow the order in the assertion. A reviewed file that already passes consumes
no attempt. A blocked, stopped or exhausted run exits with status 1.
A completed feature exits with status 0. Check `scope_passed` for the feature
and `project_passed` for the entire standard. Continue to use `mix plumbline`
in CI.

Inspect `../run-1/report.json` and `../run-1/accepted/` before you copy
changes into the project. The run directory contains source, test
evidence, prompt digests, diffs and reported token counts. Keep it private.
The task does not commit, push or update your checkout.

## Review a question

Keep `[:jido]` in `.plumbline.exs`. Run `mix plumbline` in CI.
To inspect saved evidence for the 11 Jido questions, run
`mix plumbline.climb --with-llm --only llm --agent`. Omit `--only llm`
to include all configured checks. A different selection can require a
fresh assessment. Neither command starts a model, even with `--fresh`.

With permission for three sessions, run
`mix plumbline.llm --all --live NEW_DIR --provider amp` outside CI.
This sends the Consumer, Design and Correctness questions to separate sessions
and checks each reply immediately. It excludes consumer coding tasks and
custom questions. Preview each group first to inspect the files you will share.
Every live run requires `--live NEW_DIR`. Choose a new directory outside
version control. Keep raw replies private.
Use `mix plumbline.llm --all --replay DIR` to check saved replies offline.
The batch reports each failed group and retains the successful groups.

Replay requires the exact original group prompt. After replay, each question
tracks its own selected files and any additional files cited in its findings.
Changes to unrelated files leave its result usable. Climb groups reports on
the same source line and API. Check `related` for separate IDs and claims.
Record decisions independently, even when one fix addresses several reports.

For a live question or group, use `--provider amp` with a signed-in Amp CLI. Amp uses its default mode. Omit `--model`. Claude Code
remains the default provider and runs the executable consumer trials.
Only run live reviews with permission. Use a new directory for each run.

```sh
mix plumbline.llm jido_docs --provider amp --live review-1 --trials 1
mix plumbline.llm jido_docs --replay review-1 --agent
mix plumbline.climb --with-llm --only llm.jido_docs.findings --agent --limit 1
```

To include all 11 reviews permanently, add `:jido_llm` to your standard.
The default and `:jido` omit reviews. The flag preserves existing selections.
Select individual names in declaration order with
`[llm: [targets: ["jido_accuracy", "jido_error_handling"]]]`.

### Collect three reviews

| Group | Questions |
| --- | --- |
| `jido_consumer` | Usability, discoverability, documentation, accuracy |
| `jido_design` | Consistency, simplicity, architecture, maintainability |
| `jido_correctness` | Unused code, error handling, test quality |

Use the group name in the same command as a single question. For example,
preview `mix plumbline.llm jido_consumer`. With permission, collect a fresh
answer with `mix plumbline.llm jido_consumer --live NEW_DIR`. Replay with
`mix plumbline.llm jido_consumer --replay NEW_DIR --agent`. Each group uses
one session per trial. Each selected file appears once in that session.
To opt into only one group, use `[llm: [targets: ["jido_consumer"]]]`.

The answer contains a `reviews` object keyed by question name. Each member
has its own summary, completion flag, findings and citations. Missing or
invalid members leave their own reviews unknown. An interrupted session
cannot supply evidence. Changed inputs invalidate replay of that group.
Previously checked questions remain current when their own inputs and
citations are unchanged. Replay one question separately to update only
that question. Use the question name for decisions.

### Select review sources

Docs include the README and usage rules. The entry module is `lib/APP.ex`.
Tests include available `test/APP_test.exs`, `test/plumbline/APP_test.exs`
and `test/plumbline/api_test.exs`. Each question samples only these files
unless you select others.

| Question | Default input | Independent check |
| --- | --- | --- |
| `jido_usability` | Docs | Reproduce a first task in an offline test |
| `jido_discoverability` | Docs, entry | Ask a new reader to locate the right function |
| `jido_docs` | Docs, entry | Compare documented constraints with the implementation |
| `jido_accuracy` | Docs, entry, tests | Assert an example's exact result |
| `jido_consistency` | Entry, tests | Compare signatures and intended uses |
| `jido_simplicity` | Entry, tests | Review the invariant each layer protects |
| `jido_unused` | Entry | Check direct, dynamic and external callers |
| `jido_architecture` | Entry, tests | Trace callers and review responsibility with owners |
| `jido_error_handling` | Docs, entry, tests | Reproduce a failure and retry with corrected input |
| `jido_test_quality` | Docs, entry, tests | Show that an assertion detects a known defect |
| `jido_maintainability` | Docs, entry, tests | Review the edits needed for a concrete extension |

For a package question, put plain text in
`test/plumbline/evals/first_check/question.md`. For example, ask whether
a new plugin author can measure two checks with one observation.
Select it with `[:jido_llm, {:llm, targets: ["first_check"]}]`.
Keep each question separate from executable tasks.

Package questions use the available docs and entry module. To select
other files for any question, put a literal list such as
`["README.md", "lib/plumbline/plugin.ex"]` in its `context.json`.
Existing `context.exs` lists still work. Use JSON to avoid Mix test file warnings.
Plumbline reads this list without executing it. Select README, usage rules
or Elixir, Markdown and Livebook files under `lib/` or `guides/`. You can
also select `test/**/*_test.exs` and checks under `test/plumbline/checks/`
or `checks/`. Select `test/plumbline/specs/NAME.md` and
`test/plumbline/features/NAME.feature` explicitly to review a written rule
and its examples. Plumbline excludes symbolic links and
`test/plumbline/evals/`. Select up to eight files and 128 KiB per session,
including the combined context of a group.
Preview the exact text and check that you can share it before a session.

1. Run `mix plumbline.llm --list` and `mix plumbline.llm jido_docs` offline.
2. With permission, run `mix plumbline.llm jido_docs --live NEW_DIR --model sonnet --trials 1`.
   These are the question defaults. Each answer uses a fresh tool-free
   session through [Jido Harness](#test-a-consumer-task).
3. Run `mix plumbline.llm jido_docs --replay NEW_DIR --agent`.
   The reviewer returns JSON. Replay checks completion, summary, claim,
   rationale, proposed verification and the cited file, line and quote.
   It never executes review answers. Changed inputs or missing evidence
   leave the review unknown. A valid answer with `complete: false` also
   leaves the review unknown. Climb retains its cited findings. Replay rejects
   truncated responses, malformed answers and incorrect citations.
4. Read `mix plumbline.climb --with-llm --only llm --agent`. A complete review with no open findings
   reports no issues for the selected files. A finding needs verification.
   Verify it independently before editing. For possible unused code,
   check the public API, dynamic calls and external consumers. A source
   sample cannot establish that removal is safe.

### Review individual findings

Run `mix plumbline.climb --with-llm --only llm --agent --limit 1`. The gap keeps its check
`id`. Use `finding_id` for a decision. Inspect the source, claim and
rationale. Treat `suggested_verification` as review data. Plumbline
selects the `verify` command independently. A dependency graph shows
direct references to a file. Check dynamic calls and external consumers
separately.

| Decision | Example |
| --- | --- |
| Reproduced the issue | `mix plumbline.llm jido_docs --confirm ID --reason "The example returned an error tuple"` |
| Verified the fix for a confirmed issue | `mix plumbline.llm jido_docs --resolve ID --reason "The corrected example passes the test"` |
| Found a false positive | `mix plumbline.llm jido_docs --dismiss ID --reason "The example passes the doctest"` |

Unverified and confirmed findings remain open. Climb combines repeats
before applying the limit. Required checks stay first. Among reviews,
confirmed issues precede other findings and requests for more evidence.
Climb combines requests for missing evidence by review. For a test or
source inspection, use the local `verify` arguments. Add an assertion if
the tests do not exercise the claim. For `verification: "human"` or
`"evidence"`, the argument list is empty. Follow the review criteria or
supply current evidence. Record the independent result in `--reason`.
The full assessment keeps the evidence and
decisions, including resolved and dismissed findings. The file
`plumbline/findings.json` lives under `Mix.Project.manifest_path()`.
Use the same Mix environment throughout. Clearing the manifest removes
local decisions.

After a fix changes the input, the old review stays unknown, but you can
still record what you verified. Resolve a confirmed issue, or an unverified
one whose cited line the fix changed, with the verification result. The
reason then serves as both confirmation and resolution. You can also dismiss
a finding. Confirming requires a current review.
A changed citation or new rationale requires another check. A missing
report gives an unknown result. If a later reviewer omits an open finding,
it remains open with `reported: false` until you decide it.

## Test a consumer task

Add `:llm` to read all package evaluations. Select specific targets with
`[:jido, {:llm, targets: ["custom_plugin"]}]`. Each task reports whether all
answers were complete and all scenarios passed. Reviews cannot fail CI. Missing,
incomplete or stale results are unknown. Assessment and climb only read
reports, including when you specify `--fresh`.

Create a directory under `test/plumbline/evals/NAME/` with three files.

- `task.txt` asks for a single fenced Elixir block.
- `acceptance_test.exs` contains ordinary ExUnit tests with unique literal
  names. Require `reference.ex` if present. It is absent for candidate runs.
- `reference.ex` supplies the trusted solution for the package test suite.
  Add its path to `test_ignore_filters` in `mix.exs`.

See `test/plumbline/evals/custom_plugin/` in the Plumbline checkout.
The runner uses Jido Harness. If the project lacks a compatible process
API, Plumbline runs Harness in a separate Elixir process with `Mix.install`.
The first explicit run needs Git, a native build toolchain and network access
to fetch the pinned Harness revision and its dependencies. Mix caches the
installation. Leave the project dependencies and lockfile unchanged.
Question replay, assessment and climb never install Harness.

Use the same Mix environment for scoring and assessment. Choose
`MIX_ENV=test` if the acceptance tests need test support modules.

1. Run `mix plumbline.llm --list` and `mix plumbline.llm NAME` to check the
   reference offline.
2. With permission, run `mix plumbline.llm NAME --live NEW_DIR`. This uses
   Claude Code quota for 20 sessions. Each session receives the task and
   README. Half also receive the usage rules. Tests and references stay local.
3. Review the answers in the numbered JSON files. Replay only trusted code.
   `mix plumbline.llm NAME --replay DIR` runs each answer and the hidden tests
   in a fresh BEAM. The process has your file and network permissions.
4. Inspect `mix plumbline --only llm --agent` after you enable the plugin.
   Scores for matching prompts go under `Mix.Project.manifest_path()` in
   `plumbline/llm/NAME.json`. Replays of older prompts are diagnostic only.

To try another assignment, add `prompts/beginner.txt` under the target
directory. Use `--prompt beginner` for both collection and replay. For
example, run `mix plumbline.llm custom_plugin --prompt beginner --replay DIR`
on reviewed answers for that variant. The report goes to
`plumbline/llm/custom_plugin/beginner.json`. The plugin reads only the
default report from trials that used `task.txt`.

### Check a documentation change

Save the JSON report for each set of reviewed answers. Score each set
with the docs used to generate it. Keep the task and acceptance tests fixed.

```sh
mix plumbline.llm NAME --replay OLD_DIR --agent > before.json
mix plumbline.llm NAME --diagnose before.json
mix plumbline.llm NAME --replay NEW_DIR --agent > after.json
mix plumbline.llm NAME --compare before.json after.json
mix plumbline.llm NAME --validate other-before.json other-after.json --prompt beginner
```

Diagnosis links failures to the numbered replies. Comparison shows complete
answers and scenario pass counts for each model and documentation context.
Add `--agent` for all counts. Resolve incomplete runs or model changes first.
The outcome uses only contexts where the documentation changed. Any decrease
in a scenario or complete answer count in those contexts flags a regression.
With five trials per condition, inspect individual answers before you decide.

For validation, reserve a different task before you edit the docs. Collect
and score both versions with the same `--prompt` option. Use fresh sessions
for each version. Replaying old replies can check the scorer. It cannot
measure whether the change helps new users. All three analysis commands
read saved reports offline and leave the assessment unchanged.

## Test a mutation

Run `mix plumbline.mutate measurement` in Plumbline to change one expression
at a time. The command first checks the unchanged module. It stops if any
baseline suite fails. It writes `mutations/measurement.json` under the
invoking project's Plumbline evidence directory.
It does not edit the source or replace the project's compiled module.

The target in `test/plumbline/mutations/measurement.exs` is a literal list.

```elixir
[
  source: "lib/plumbline/measurement.ex",
  exunit: "test/plumbline/measurement_test.exs",
  lynx: "test/laws/measurement_test.exs",
  sites: ["n < min", {"a - b", 1}, "a < b"]
]
```

A target name can include dots, as in `cart.total`. A string in `sites`
must match one expression. To select a repeated expression, give
its occurrence, starting at 1. Omit `lynx` to run only ExUnit. If you
supply both suites, each uses the same compiled change with debug information.
Plumbline checks that Lynx translated the module. A rejected proof means
Lean could not verify that proof. Use a concrete input to establish a defect.

### Investigate survivors

The original ExUnit run counts calls to each target function. A call does
not establish that the test executed the changed line. If the counter is
unavailable, the report shows `unknown`.

To compare survivors with independent ExUnit tests, add
`controls: ["test/other_test.exs"]` to the target or repeat `--control FILE`
for a focused run. Use separate files. Try this in Plumbline.

```sh
mix plumbline.mutate measurement --test-path test/plumbline/assessment_test.exs \
  --control test/plumbline/measurement_test.exs
```

The controls must pass on the original code. They run on the same compiled
change if either suite reports a survivor. A failing control identifies a
useful comparison. It gives no detection credit to the selected suite.
The report and climb put changes in called functions that both test sets
missed ahead of control detections and uncalled functions. Check the input
and expected result before changing a test. The focused example exits 1
for unreviewed survivors and leaves the full assessment evidence intact.

### Find and run changes

For a larger target, use `sites: :auto`. This example limits discovery to
comparisons and guards in one module tree.

```elixir
[
  source: "lib/cart/**/*.ex",
  modules: ["Cart.*"],
  exunit: ["test/cart_test.exs", "test/cart/**/*_test.exs"],
  operators: [:comparison_swap, :guard_removal],
  sites: :auto
]
```

Use file names, directories or globs. Each pattern must match project files. Use
`"Cart.total/1"` to select a function. Without `source`, Plumbline finds
the selected modules in the project source paths. Without `operators`,
it tries all 13 operators.

| Change | Operators |
| --- | --- |
| Values | `boolean_flip`, `integer_shift`, `string_empty`, `return_nil` |
| Expressions | `comparison_swap`, `arithmetic_swap`, `logical_swap`, `condition_negate` |
| Removals | `statement_removal`, `guard_removal`, `clause_removal`, `element_removal`, `ecto_where_removal` |

Preview the sites before you run them. You can also inspect a module
without a target file.

```sh
mix plumbline.mutate cart --list
mix plumbline.mutate cart --only m001,m002 --fail-fast
mix plumbline.mutate cart --jobs 2 --checkpoint --out tmp/cart.json
mix plumbline.mutate cart --resume PATH_FROM_CHECKPOINT
mix plumbline.mutate cart --fail-fast --prioritize tmp/cart.json
mix plumbline.mutate probe --module Cart --test-path test/cart_test.exs --list
```

- Plumbline assigns IDs before `--only`. Keep the module selection and
  source unchanged when you reuse an ID. Focused and fail-fast runs write
  `NAME.focused.json`. They leave the full evidence intact.
- `--fail-fast` stops at a detection. Its credit is partial. A prior report
  can suggest a test to try first. That test must pass alone on the original.
  A previous verdict cannot supply a new result.
- Use `macros: true` and `recompile: ["lib/checkout.ex"]` for a macro
  provider and its callers in compilation order. Use `selective_recompile: true`
  to trace compile-time calls. Uncertain dependencies use the full list.
- By default, one worker runs at a time. Each suite runs in a fresh VM
  in a temporary project copy. The build and dependencies are shared.
  Run trusted tests only. Absolute paths and external services remain accessible.
- `--max-mutants-per-worker` sets the maximum group size for verification
  (default 50). Each group must pass another run of the original suites.
  `--resume` rechecks the inputs and original tests before it accepts a group.
- `--seed` defaults to 0. `--timeout` sets the test timeout in milliseconds.
  By default, Plumbline uses five times the slowest original test, with a
  minimum of 1000 ms. `--max-runtime` limits the whole job in milliseconds.
  The default is one hour. Interrupted results cannot pass.

### Review the results

The report lists changes under `mutants` and individual results under
`results`. See `matrix.exunit` and `matrix.lynx` for each suite. Tag tests
with `requirement`, `obligation` or `obligations` to group detections.
A named feature and scenario also identify a requirement. Total and unique
counts use full runs only. A test with no unique detection gets a warning.
Use `@tag mutation_blind: "reason"` to record a known overlap.

An automatic change that cannot compile is `invalid`. It earns no credit
and stays out of the score. An empty run, a failed baseline, invalid
explicit sites, a stopped worker, missing tests or stale evidence cannot
establish a pass. Test timeouts get no detection credit.
A change that crashes test loading through the changed modules is a
`load_error`. It gets no detection credit and needs a review. A crash
anywhere else stops the run as an infrastructure error.

Review each survivor in `test/plumbline/mutations/NAME.reviews.json`.
Copy the exact `site` and `suite` from the report. For example, a reviewer
can record a missing boundary assertion.

```json
[
  {
    "site": "lib/cart.ex:4:31 comparison_swap < -> <=",
    "suite": "exunit",
    "decision": "test_gap",
    "reason": "Add a test at the limit."
  }
]
```

You can identify the same change by `at`, `operator` and `mutation`, or
by `unit`, `from` and `to`. Use a 1-based `occurrence` for repeated changes.
Only `unpromised` permits a unit with `"mutation": "*"`. Use `decision-hole`
with `"target": "Cart.total/1"` to record an unresolved decision for a
function. A target can also name a module or file. A decision for one
implementation cannot cover a shared protocol body. These changes stay
open. A stale, duplicate or ambiguous review invalidates the result.

The mutation command returns 1 for unreviewed survivors or an invalid
run. A valid review can record `test_gap`, `proof_gap`, `log-only`,
`dead-code`, `evaluation-gap`, `decision-hole`, `unpromised` or `equivalent`.
A timeout needs a `timeout` review, and a load crash needs a `load-error`
review. Only `equivalent` and `load-error` close a survivor for the
required `:mutation` check. The score is informational.

Add `:mutation` to require every configured target, or use
`[:plumbline_default, {:mutation, targets: ["measurement"]}]`. Run
`mix plumbline.climb --agent --limit 1` to inspect the first gap. Assessment and climb read saved
evidence, even with `--fresh`. Rerun mutations explicitly after changes
to code, tests, configuration or the toolchain.
