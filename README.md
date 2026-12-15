# Plumbline

Plumbline brings the quality practices of [Jido](https://github.com/agentjido/jido)
and [ReqLLM](https://github.com/agentjido/req_llm) into one highly opinionated
Mix task for Elixir packages.
It runs the checks you would usually assemble in a `mix quality` or
`mix precommit` alias, detects optional tools and reports which checks passed.
Developers get a readable summary. Coding agents can request the same
results in a compact format that uses less context.

## Install from GitHub

Use Elixir 1.20 or later. Add the GitHub tag to `deps/0` in `mix.exs`.
The dependency is available only in development and test. Keep the resolved
revision in `mix.lock`. This release is available through GitHub only.

```elixir
{:plumbline, github: "agentjido/plumbline", tag: "v0.5.0", only: [:dev, :test], runtime: false}
```

For local development with sibling checkouts, use
`{:plumbline, path: "../plumbline", only: [:dev, :test], runtime: false}` instead.

## Check a package

```sh
mix deps.get
mix plumbline
```

The default command runs the checks on the current folder, including local edits.
It prints tool output and a summary. It reports findings without failing the
shell for quality gaps. Use `mix plumbline.ci` to enforce the result.
Neither command repairs the code. No Git history or previous report is required.

| Command | Action |
| --- | --- |
| `mix plumbline --agent` | Run a fresh assessment and return compact JSON. |
| `mix plumbline --report` | Read the last matching assessment. Add `--agent` for JSON. |
| `mix plumbline.climb` | List up to five repairs from the matching result. |
| `mix plumbline --only coverage` | Run the ordinary suite with line diagnostics. |
| `mix plumbline.ci` | Run all checks again and exit 1 on required failures. |
| `mix plumbline --help` | Show commands and supported focused checks. |

Run the default command again after edits. Use `--report` after CI to avoid
repeating the suite. The [design draft](docs/design-draft.md) describes future
options, including profiles and local step ordering.

## Quality standards

The measured standard is the highest consecutive level that passes.

| Level | Checks |
| --- | --- |
| Build | Compile without warnings, verify formatting, check unused lock entries and check compile cycles. |
| Readable | Pass strict Credo and enabled rule packs. |
| Tested | Pass the ordinary ExUnit suite and meet the line coverage threshold (90% by default). |
| Documented | Pass Doctor and any enabled package rules or inventory checks. |
| Type checked | Pass Dialyzer and check for unused filters. |

The current runner combines ordinary tests with coverage and can run API
checks after a test failure. Coverage and the six independent steps support focused runs.
Without a lock, all enabled checks are required. Existing users can still
[review the current lock and API options](#current-command-reference).

### Inspect uncovered lines

```sh
mix plumbline --only coverage
mix plumbline --only coverage --agent
```

Both commands run the ordinary suite with native Mix coverage in the test
environment. They use the same threshold and module exclusions as Plumbline
CI. The focused run leaves the full CI result unchanged.

The agent receives JSON with the number of covered lines, total lines,
percentage, threshold and gap. The gap is the number of additional lines
needed at the current total. Each file has a path, a count of missed lines
and inclusive line ranges. Files with the most missed lines come first.
Look for an untested behavior in those ranges. Add an assertion and rerun.
A failed suite returns a nonzero exit code even if coverage meets the target.

ExCoveralls is optional for projects that need its export format. Its line
filters can change the percentage. Plumbline uses only the native result
for the ladder. Keep reporting dependencies in the test environment.

### Check optional tools

Declare these direct dependencies in the Mix environment that runs Plumbline.
CI runs each available command separately. Use the same command to investigate
a failure. Set the key to `false` in `.plumbline.exs` to disable it, or set it
to `true` to require the command even if the dependency is removed.

| Key | Command | Pass condition |
| --- | --- | --- |
| `:ex_dna` | `mix ex_dna --max-clones 0` | ExDNA finds no duplicate blocks under the project settings. |
| `:covenant` | `mix covenant.check` | Covenant verifies the active obligations against the contract tests. |
| `:reach` | `mix reach.check --arch` | Reach finds no violations of the configured architecture rules. |

StreamData properties run in the ordinary test suite. To use Benchee, call it
in a test tagged `:bench` under `test/perf` and assert a measurement limit.
Enable `:performance` and include a separate test tagged `:load`.

### Run six independent steps

After the five cumulative standards, Plumbline reports six independent
results. Each enabled step must pass. Add this selection to `.plumbline.exs`
to reproduce Tune's setup. Replace the module names and obligation IDs for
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
contract under `test/plumbline/`. The `public_api` block marks the declarations
that require review when they change. An agent can change private functions,
move implementation code or replace an internal dependency while the contract
and the behavior tests continue to pass.

[Covenant](https://github.com/tools4imps/covenant) links named obligations
to the tests that prove them. Apply the same idea here. Name the module in
a declaration test and name each observable promise in a behavior test.
Plumbline can check the declarations without a Covenant dependency.

### Example with ReqLLM

Callers rely on `ReqLLM.generate_text/3`, `ReqLLM.stream_text/3` and
`ReqLLM.generate_object/4`. A maintainer can capture the entry module once
after installing Plumbline in ReqLLM.

```sh
mix plumbline.api.generate ReqLLM
```

Review `test/plumbline/req_llm_test.exs` against the compatibility policy.
The generator reads the current compiled API. It cannot decide which changes
the maintainer intended. This excerpt shows how the default arguments expose
two arities for each call.

```elixir
defmodule Plumbline.ReqLLMTest do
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
mix test test/plumbline/req_llm_test.exs
```

If a declaration changes, inspect the diff. Restore the expected API or
request approval for the change. Never regenerate the test to clear a failure.

### Lines to add to the host project

For `README.md` in ReqLLM, after adopting the contract:

> The public API is defined by our [compatibility policy](guides/compatibility.md) and checked by [module contracts](test/plumbline/) and [behavior tests](test/contracts/).

For `AGENTS.md`:

> Preserve the public API in `test/plumbline/` and the behavior in `test/contracts/`. You may refactor internals. Get maintainer approval before changing a public contract or its expected results.

## Current command reference

### Capture a public API

Choose one public module at a time. Generate its test once. Review the
declarations and keep the file in version control.

```sh
mix plumbline.api.generate MyPackage
mix test test/plumbline
mix plumbline.ci
mix plumbline --report
mix plumbline.climb --propose
```

For example, `test/plumbline/my_package_test.exs` can contain this contract.

```elixir
defmodule Plumbline.MyPackageTest do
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

`mix plumbline --report` reports the file count, lock status and last matching check result.
The status `protected · failed` means the approved test files match the lock
and the API check failed. Run `mix test test/plumbline` to inspect the diff.
An API failure blocks CI and proposals at every standard. It leaves the ladder
measurement intact.

See the tests for [Plumbline](test/plumbline/plumbline_test.exs),
[Plumbline.Plugin](test/plumbline/plumbline/plugin_test.exs) and
[Plumbline.APICase](test/plumbline/plumbline/api_case_test.exs).

### Protect an improvement

```sh
mix plumbline.climb --propose           # Highest measured standard
mix plumbline.climb --propose build     # Start with the build and any API contracts
mix plumbline.climb --propose readable  # Include strict Credo
```

Choose one form. The command uses the last matching assessment. It writes
only `cover/plumbline.lock.next`. A maintainer reviews the proposal and can
adopt it as `plumbline.lock` in the project root under version control.

A proposal can protect any standard from the approved one through the
measured one. It must improve protection. On a first run, failures above
the measured standard can cause CI to exit 1 and still permit a proposal.
Stale results, a regression, a failed API contract or a failed standalone
check block proposals.

For example, a package that meets `type_checked` with 94.90% coverage
and no API tests gets this proposal.

```text
plumbline 1
through type_checked
coverage 94
```

The first line identifies the file format. The second line names the last
required standard. Starting with `tested`, the lock also protects coverage
in whole percentage points. In this example 94.01% passes and 93.99% fails.
A higher coverage floor or new API protection can strengthen the same standard.

**Protect the comparison itself.** By default, Plumbline reads the local lock.
To catch a removed or weakened lock, a trusted CI job must supply a separate copy
from the approved base revision.

```sh
PLUMBLINE_BASE_LOCK=/path/to/approved/plumbline.lock mix plumbline.ci
```

Use that option after initial adoption. Missing or invalid trusted files fail the
check. Keep the required job and its inputs under independent review.

A proposal includes an `api` line if API tests exist. Its SHA-256
digest covers the relative paths and exact contents of those files. After
approval, adding, editing, moving or deleting an API test fails CI. This also
protects edits that skip a test. Other ExUnit files stay outside the digest.
For a planned API change, a maintainer must review the test diff and the new
digest in `Plumbline.report().api.digest` before updating the trusted baseline.
The local proposal command cannot approve a changed contract.

### Elixir API

Call these functions from a Mix task or from `iex -S mix` in the package root.

```elixir
report = Plumbline.report()       # Read local evidence without running checks
report.state                      # :unmeasured, :stale or :measured
report.measured                   # Last standard met, e.g. :tested, or nil
report.protected                  # Approved standard, e.g. :build, or nil
report.standards                  # Ordered {id, title, issues} rows
report.api.status                 # :none, :unprotected, :protected or :changed
report.api.result                 # :unverified, :passed or :failed
report.next                       # First action shown by mix plumbline
report.suggestions                # All distinct actions in priority order
Plumbline.climb()                 # Preview protection and up to five repairs
Plumbline.climb(limit: 10)        # Preview a larger batch

result = Plumbline.ci()           # Execute the plan and record evidence
result.failures                   # Empty when every required check succeeded
result.advisories                 # Findings above the approved standard
Plumbline.climb(propose: true)    # {:ok, lock_text} or {:error, reason}
Plumbline.climb(propose: :tested) # Request a specific standard
```

Only the Mix command with `--propose` writes the candidate file.
Use the same Mix environment locally and in CI. CI runs tests with `MIX_ENV=test`.

### Evidence and stale results

`mix plumbline` shows which checks are enabled and why. Full runs write a local report
to `cover/plumbline-run.json`. The report matches the project name, Mix environment,
Elixir version, ordered standards, effective checks and selected project files.
The report stores each check failure before it applies the lock. Changing
only the lock lets you see how a new requirement affects the same evidence.
Changed source or settings require a new run. The last numeric coverage total in
`cover/plumbline.txt` can come from a failed run. CI always runs fresh checks.
Do not commit either local report.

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

In the current checkout, CI runs the selected rules together as `credo.extra`. This strict pass uses
Credo's default file selection. The regular `credo` pass still uses your
`.credo.exs`, including its file exclusions. A missing rule is a configuration error.

## Override defaults

Create `.plumbline.exs` in the host root only to change defaults. The tasks
evaluate this file as Elixir. Return a keyword list.

```elixir
[
  dialyzer: false,
  format: true,
  xref: [max_cycles: 2],
  coverage: [threshold: 95],
  credo: [strict: false],
  ex_slop: [exclude: [ExSlop.Check.Readability.StepComment]]
]
```

Use `false` to disable a check or `true` to require it. Settings alone keep
automatic detection. Add `enabled: true` to the settings to require a check.
The host must supply the required dependencies. `credo: false` disables both
Credo passes. `strict: false` leaves strictness to the regular project's config.
The coverage threshold accepts a percentage from 0 to 100. It applies only
to the Plumbline run. Set `coverage: false` to skip the coverage suite when
another CI job handles it. API checks stay active and have no disable option.

## Write a plugin

Each built-in and external plugin implements [Plumbline.Plugin](lib/plumbline/plugin.ex).
Put the module in a dependency available to Mix. Return the task and arguments
as strings, plus a short description. Keep `check/0` free of side effects.

```elixir
defmodule MyChecks.PublicAPI do
  @behaviour Plumbline.Plugin

  @impl true
  def check, do: {~w(api.check --strict), "check public exports"}
end
```

The host must supply the example `mix api.check` task. For a Credo plugin,
return the source package and its check modules instead.

```elixir
defmodule MyChecks.Async do
  @behaviour Plumbline.Plugin

  @impl true
  def check do
    {:credo, :oeditus_credo, [OeditusCredo.Check.Refactoring.AvoidUnawaitedTaskAsync]}
  end
end
```

Plumbline reads the compiled modules of direct dependencies in the current
environment. It discovers plugins by their behaviour. No registration is needed.
A plugin can implement `check/1` to accept custom settings. Use the module name
as the override key, for example `[{MyChecks.PublicAPI, false}]`.
