# Plumbline

**One opinionated quality check for Elixir packages.** Plumbline turns the
checks you would put in a `mix quality` or `mix precommit` alias into a
report that tells you what passed, what failed and what to fix first.

The rules come from work on [Jido](https://github.com/agentjido/jido) and
[ReqLLM](https://github.com/agentjido/req_llm). Maintainers get a console
report. Coding agents get the same findings as JSON. You decide what to
change and what to enforce in CI.

[Install from GitHub](#install-from-github) · [Quality steps](#quality-steps) ·
[Protect a public API](#mark-a-public-api) · [Configure checks](#override-defaults)

## Check a package

Run this in the project root, including when you have uncommitted edits.

```sh
mix plumbline
```

Suppose every test passes, but a parser still has untested error paths.
Here is an abbreviated example of the output from v0.5.0.

```console
Plumbline · compile
Plumbline · format
Plumbline · deps.unlock
Plumbline · xref
No cycles found
Plumbline · credo
Plumbline · coverage · minimum 90%
Result: 42 passed
Plumbline · coverage failed (check exit 3)
Plumbline · doctor
Doctor validation has passed!
Plumbline · dialyzer
Total errors: 0, Skipped: 0, Unnecessary Skips: 0

example 1.2.0 · Plumbline 0.5.0 · dev
CI         FAIL · no lock · all enabled checks required
Protected  none
Measured   Readable · 86.0% coverage
Failed     coverage
Next       Tested · Raise coverage from 86.0% to at least 90%.
  Build         met
  Readable      met
  Tested        Raise coverage from 86.0% to at least 90%.
  Documented    checks passed · reach Tested first
  Type checked  checks passed · reach Tested first
```

The package reached **Readable**. Doctor and Dialyzer passed, but the next
level is **Tested**. Closing the coverage gap would also unlock the two
higher levels if the other results stay green.

## Inspect the gaps

### Human view

```console
$ mix plumbline.climb --limit 1
Protected  none
Measured   Readable · 86.0% coverage
Available  Readable · mix plumbline.climb --propose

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
Ask for details on the failed step. Here is the same coverage example with
the JSON formatted for reading.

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
mix plumbline --report [--agent]       Read local evidence
mix plumbline --only STEP [--agent]    Run a focused check
mix plumbline.ci                       Fail on required findings
mix plumbline.climb                    List repairs from local evidence

Steps: coverage api examples usage_rules components obligations performance
```

The default command reports quality failures without failing the shell.
Use `mix plumbline.ci` in a workflow or Git hook to enforce required checks.
Run `mix plumbline --report` after CI to read its result without repeating it.

## Quality steps

The ladder has five cumulative levels. Each row below gives a configuration
key and the condition for passing that check. A later check can pass even
when an earlier level blocks progress.

| Level | Step | When it runs | What does a pass mean? |
| --- | --- | --- | --- |
| Build | `:compile` | Default | `mix compile --warnings-as-errors` succeeds. |
| Build | `:format` | Formatter configured | `mix format --check-formatted` finds no differences. |
| Build | `:unused_deps` | Lockfile present | `mix deps.unlock --check-unused` finds no unused entries. |
| Build | `:xref` | Default | The compile-connected dependency graph has no cycles. |
| Readable | `:credo` | Default | `mix credo --strict` passes, as does the extra pass when rule packs are present. |
| Tested | `:coverage` | Default | The ordinary ExUnit suite passes and native line coverage meets the threshold, 90% by default. |
| Documented | `:doctor` | Default | The standard policy requires complete module docs, function docs, specs and struct types. |
| Documented | `:package_rules` | Opt in | Module groups, guide navigation and numbered examples pass the [package rules](docs/quality-ladder.md#package-structure-rules). |
| Documented | `:inventory` | Opt in | The project contains the [declared files and records](docs/quality-ladder.md#component-and-usage-rules). |
| Type checked | `:dialyzer` | Default | Dialyzer reports no type warnings or unused filters. |

### Independent steps

These checks can fail CI at any level. Run one with `mix plumbline --only STEP`.
Use the name without the leading colon. A focused run leaves the full report unchanged.

| Step | What does a pass mean? |
| --- | --- |
| `:api` | Reviewed declarations match the compiled public API. Contracts in `test/plumbline/` activate this check. |
| `:examples` | Each numbered lesson has a passing test tagged `:example`. |
| `:usage_rules` | The usage rules have a title and populated section, and the package lists the file for distribution. |
| `:components` | Required components have unique entries, ownership text and local documentation pages. |
| `:obligations` | Each required obligation exists and has a passing test tagged with its ID. |
| `:performance` | Separate load and benchmark tests run and pass their assertions. |

Ordinary tests run with coverage. The API check can still run if an ordinary
test fails. Without a lock, every enabled check is required.

Native Mix supplies the coverage result. ExCoveralls is optional for projects
that need its export format. Its line filters can change the percentage.
Plumbline counts coverage once.

### Optional Credo rules

A direct dependency activates its selected rules in the current Mix
environment. Plumbline runs these rules together as `credo.extra`.
Each enabled pack must have zero findings. See the [rule catalog](docs/credo.md).

| Dependency and configuration key | Selected rules |
| --- | ---: |
| `:credo_contrib` | 3 |
| `:credo_naming` | 1 |
| `:ex_slop` | 10 |
| `:jump_credo_checks` | 5 |
| `:lex_credo` | 4 |
| `:oeditus_credo` | 5 |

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

## Install from GitHub

Use Elixir 1.20 or later. Add the GitHub tag to `deps/0` in `mix.exs`.
The dependency is available only in development and test. Keep the resolved
revision in `mix.lock`. This release is available through GitHub only.

```elixir
{:plumbline, github: "agentjido/plumbline", tag: "v0.5.0", only: [:dev, :test], runtime: false}
```

Run `mix deps.get` after editing `mix.exs`.

For local development with sibling checkouts, use
`{:plumbline, path: "../plumbline", only: [:dev, :test], runtime: false}` instead.

The [design draft](docs/design-draft.md) preserves the proposed interface,
including profiles and local step ordering. Those options are not in v0.5.0.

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

```markdown
The public API is defined by our [compatibility policy](guides/compatibility.md)
and checked by [module contracts](test/plumbline/) and
[behavior tests](test/contracts/).
```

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
