---
title: Proposed interface
status: historical
last-reviewed: 2026-12-17
source: docs/design-draft.md
---

# Proposed interface

> **Historical document.** The proposed `--setup` option is absent from the
> [Mix command](../../lib/mix/tasks/plumbline.ex).

These examples describe design ideas. See the [current commands](../../README.md) for the working interface.

## Check a package

Run Plumbline from the project root. This example shows a package with
ExSlop and ExDoc installed and local changes since the last commit.

```console
$ mix plumbline
Checking example 1.2.0 · hex_library (a1b2c3d + uncommitted changes)

Running 14 quality steps...

Quality report
  PASS  Build                No warnings
  PASS  Formatting           All files formatted
  PASS  Unused dependencies  No unused lock entries
  PASS  Compile cycles       No cycles
  PASS  Hex audit            No findings
  PASS  ExUnit               342 tests, 0 failures
  FAIL  Credo                1 finding       mix plumbline --only credo
  FAIL  Coverage             81.4% (min 90%) mix plumbline --only coverage
  PASS  Doctor               100% docs and specs
  PASS  Dialyzer             No warnings
  PASS  Public API           3 contracts passed
  PASS  Package build        Archive built
  PASS  Documentation build  No warnings
  FAIL  ExSlop               2 findings      mix plumbline --only ex_slop

Result  11 of 14 steps passed, 3 failed
```

Each run checks the current folder. A clean Git checkout shows the commit ID.
Outside Git, Plumbline shows the project name and version. No previous
report or Plumbline lock is needed.

## Inspect the gaps

### Human view

Each failed step shows its own command. The project Credo pass found one
issue. The separate ExSlop pass found two more.

```console
$ mix plumbline --only credo
  lib/parser.ex:112    Credo.Check.Refactor.Nesting
    Code is nested 4 levels deep. The configured maximum is 3.

Credo  FAIL  1 finding

$ mix plumbline --only ex_slop
  lib/options.ex:42    ExSlop.Check.Warning.DualKeyAccess
    The lookup for timeout uses both atom and string keys.

  lib/options.ex:67    ExSlop.Check.Warning.DualKeyAccess
    The lookup for enabled uses both atom and string keys.

ExSlop  FAIL  2 findings
```

### Agent view

Add `--agent` to get plain text with no progress messages, color or
explanatory paragraphs. Start with the whole package. The summary
shows each step in order. The last line gives the command for the first gap.

```console
$ mix plumbline --agent
pass build format unused_deps xref audit exunit
fail credo:1 coverage:81.4%<90%
pass doctor dialyzer api package docs
fail ex_slop:2
next mix plumbline --only credo --agent
```

Run both focused commands to get all three findings. Each rule appears once.
Group locations in the same file under one path. Each entry gives a line
number, function and the evidence needed to inspect the code.

```console
$ mix plumbline --only credo --agent
FAIL credo 1
Credo.Check.Refactor.Nesting
  lib/parser.ex
    112 parse/2 depth=4 max=3

$ mix plumbline --only ex_slop --agent
FAIL ex_slop 2
ExSlop.Check.Warning.DualKeyAccess
  lib/options.ex
    42 fetch/2 :timeout "timeout"
    67 fetch/2 :enabled "enabled"
```

The agent can open the relevant function and check its callers. For example,
the lookup at line 67 needs to preserve an explicit `false` value. The
agent chooses the edit and reruns the same command. A clean result takes
one line.

```console
$ mix plumbline --only credo --agent
PASS credo 0 findings
```

Both views use the same checks, thresholds and ordering. Omit a function
or expression if the check cannot identify it. Keep the location and rule.
For tools that need structured fields, use `--json`.

### Coverage gap

For coverage, inspect where the tests missed code. The target applies to
the whole package. In this example, 43 more lines need coverage if the
number of executable lines stays the same.

```console
$ mix plumbline --only coverage
Checking example 1.2.0 · ExUnit with line coverage

  lib/parser.ex     52 uncovered lines
  lib/options.ex    41 uncovered lines

Coverage  FAIL  407 of 500 lines covered (81.4%)
Target          450 of 500 lines (90%)
Gap             43 lines (8.6 percentage points)
```

After a change, rerun the same focused command. Run `mix plumbline` again
to check the whole package. Each command measures the files on disk.

## Show help

```console
$ mix plumbline --help
Check the Elixir package in the current folder.

Usage
  mix plumbline [--only STEP] [--agent | --json]
  mix plumbline --setup [--only STEP]
  mix plumbline --help

Options
  --only STEP  Run one step and show all findings.
  --agent      Print compact text for a coding agent.
  --json       Print structured results and findings.
  --setup      Validate tools and configuration without running checks.
  --help       Show this help without running checks.

Default step order
  build  format  unused_deps  xref  audit  exunit
  credo  coverage  doctor  dialyzer  api  package
  release  docs  credo_contrib  credo_naming  ex_slop  jump_credo_checks  lex_credo
  oeditus_credo  ex_dna  reach  covenant  stream_data  propcheck
  hegel_elixir  benchee  burnish  lynx

Examples
  mix plumbline
  mix plumbline --only credo --agent
  mix plumbline --only coverage --json

Related tasks
  mix plumbline.ci                   Exit 1 if a required check fails.
  mix plumbline.api.generate MODULE  Create an API test for review.

Configuration
  .plumbline.exs  Select a profile and override its defaults.
```

Plumbline does not edit the package during an assessment. The maintainer
decides whether a failing CI command blocks a merge or release.

## Choose a profile

A profile is a set of defaults that Plumbline maintains. Select one in
`.plumbline.exs` based on what the project delivers. For example, a Phoenix
application deployed as an OTP release needs one setting.

```elixir
[profile: :otp_release]
```

| Profile | Use it for | Build verification |
| --- | --- | --- |
| `:library` | An internal library shared between projects | Compile and test the library. |
| `:hex_library` | A package distributed through Hex, including a Phoenix component | Also build the Hex archive locally. |
| `:application` | An application deployed from source | Compile and test the application. |
| `:otp_release` | An application deployed as an OTP release, including a Phoenix server | Also assemble the release locally. |

Library profiles include Doctor by default. Application profiles make Doctor
optional. All profiles use the same step names and order. Public API contracts
run whenever present. A profile never publishes a package or deploys a release.

An explicit profile wins. Otherwise, use `:hex_library` for explicit package
metadata or `:otp_release` for an explicit release configuration. When both
or neither are present, run the shared checks and report the profile as
undetermined. Show the reason in setup output. A Phoenix dependency alone
does not select a profile.

Apply the profile defaults first, then detect optional tools and apply local
overrides. A locally required tool still fails setup if it is missing.

## Quality steps

Each **quality step** has a command you can run independently. A **finding** identifies one gap
reported by that command. Start with the first failed step. Use its name
with `--only` to inspect the details.

Installing a supported Credo package opts the project into its step. Plumbline
detects direct dependencies in the active Mix environment. No registration
is needed. Use `.plumbline.exs` to disable a package or exclude individual rules.

| Default order | Step atom | Quality step | Runs when | Mix command | What does a pass mean? |
| --- | --- | --- | --- | --- | --- |
| 1 | `:build` | Build | Default | `mix compile --warnings-as-errors` | Compilation succeeds without warnings. |
| 2 | `:format` | Formatting | Formatter configured | `mix format --check-formatted` | All configured files match the formatter output. |
| 3 | `:unused_deps` | Unused dependencies | Lockfile present | `mix deps.unlock --check-unused` | The lockfile has no unused entries. |
| 4 | `:xref` | Compile cycles | Default | `mix xref graph --format cycles --label compile-connected --fail-above 0` | There are no compile-connected cycles. |
| 5 | `:audit` | Hex audit | Hex dependencies | `mix hex.audit` | Hex reports no unacknowledged retirements or security advisories for locked dependencies. |
| 6 | `:exunit` | ExUnit | Default | `mix test --exclude plumbline_api` | The ordinary suite runs without failures. |
| 7 | `:credo` | Credo | Default | `mix credo --strict` | The project passes strict Credo. |
| 8 | `:coverage` | Coverage | Default | `mix test --cover --exclude plumbline_api` | Line coverage meets the configured minimum, 90% by default. |
| 9 | `:doctor` | Doctor | Library profiles | `mix doctor --config-file <policy> --raise --failed` | Required module docs, function docs, specs and struct types are present. |
| 10 | `:dialyzer` | Dialyzer | Default | `mix dialyzer --list-unused-filters` | Type analysis reports no warnings or unused filters. |
| 11 | `:api` | Public API | API contracts present | `mix test --only plumbline_api test/plumbline` | The selected contracts run and the compiled declarations match the reviewed API. |
| 12 | `:package` | Package build | `:hex_library` | `mix hex.build` | Hex builds the package archive without publishing it. |
| 13 | `:release` | Release build | `:otp_release` | `mix release` | Mix assembles the configured OTP release locally. |
| 14 | `:docs` | Documentation build | Optional · `ex_doc` | `mix docs --warnings-as-errors` | ExDoc builds the documentation without warnings. |
| 15 | `:credo_contrib` | CredoContrib | Optional · `credo_contrib` | `mix plumbline --only credo_contrib` | No findings from the 3 selected rules. |
| 16 | `:credo_naming` | CredoNaming | Optional · `credo_naming` | `mix plumbline --only credo_naming` | Module names match their file paths. |
| 17 | `:ex_slop` | ExSlop | Optional · `ex_slop` | `mix plumbline --only ex_slop` | No findings from the 10 selected rules. |
| 18 | `:jump_credo_checks` | Jump Credo Checks | Optional · `jump_credo_checks` | `mix plumbline --only jump_credo_checks` | No findings from the 5 selected rules. |
| 19 | `:lex_credo` | LexCredo | Optional · `lex_credo` | `mix plumbline --only lex_credo` | No findings from the 4 selected rules. |
| 20 | `:oeditus_credo` | OeditusCredo | Optional · `oeditus_credo` | `mix plumbline --only oeditus_credo` | No findings from the 5 selected rules. |
| 21 | `:ex_dna` | ExDNA | Optional · `ex_dna` | `mix plumbline --only ex_dna` | No duplicate blocks exceed the configured limit in the current folder. |
| 22 | `:reach` | Reach | Optional · `reach` | `mix plumbline --only reach` | The project defines architecture rules and no dependency violates them. |
| 23 | `:covenant` | Covenant | Optional · `covenant` | `mix plumbline --only covenant` | Every active obligation has a passing contract test. |
| 24 | `:stream_data` | StreamData | Optional · `stream_data` | `mix plumbline --only stream_data` | The configured properties ran and passed. |
| 25 | `:propcheck` | PropCheck | Optional · `propcheck` | `mix plumbline --only propcheck` | The selected properties or state machine tests ran and passed. |
| 26 | `:hegel_elixir` | Hegel | Optional · `hegel_elixir` | `mix plumbline --only hegel_elixir` | The selected generated cases ran and passed. |
| 27 | `:benchee` | Benchee | Optional · `benchee` | `mix plumbline --only benchee` | The benchmark suite ran and met its configured limits. |
| 28 | `:burnish` | Burnish | Optional · `burnish` | `mix plumbline --only burnish` | The read-only comparison completed and reported no differences in the selected files. |
| 29 | `:lynx` | Lynx | Optional · Lynx configured | `mix plumbline --only lynx` | Verification completes for every selected target with no unresolved obligations. |

Only applicable steps count toward the total. The example
above uses `:hex_library` with ExSlop as its only optional Credo package, so it runs 14 steps.
Adding `lex_credo` enables four more rules in a separate LexCredo step.
See the [rule catalog](../credo.md) for all 28 rules and their sources.

Hex audit uses registry data. If the registry is unavailable, report the
audit as unavailable. A package build creates a local archive only.

If compilation fails, the run stops. If ordinary tests fail, Plumbline
skips the API suite and continues with independent checks. The report
distinguishes **not run** (a prerequisite failed) from **not applicable**
(for example, no API contracts exist). Neither counts as a pass.

Within each step, sort findings by rule, relative file path and source
location. Keep the same order for the same inputs and check results.
An agent can compare successive outputs without a separate history file.

### Change the order locally

Use the step atoms in `.plumbline.exs`. For example, run ordinary tests
immediately after compilation and bring LexCredo forward when installed.

```elixir
[
  order: [:build, :exunit, :credo, :lex_credo],
  coverage: [threshold: 95]
]
```

Plumbline runs the listed steps first, then the remaining steps in default
order. If optional LexCredo is absent or disabled, Plumbline skips it. Listing a step
does not enable it. Omitting a step does not disable it.

The report follows the same order. Use the atom name without the leading
colon on the command line, for example `mix plumbline --only lex_credo`.

Reject unknown or duplicate atoms and orders that violate prerequisites.
Build must come first. ExUnit must precede Public API.

### Require an optional tool locally

By default, Plumbline runs recognized tools installed as direct dependencies
in the active Mix environment. A missing optional tool adds no step to the
report. A maintainer can require a tool in `.plumbline.exs` so its absence
shows up as a gap.

For example, Jido could require ExSlop and run it immediately after Credo.

```elixir
[
  order: [:build, :exunit, :credo, :ex_slop],
  required: [:ex_slop]
]
```

`order` controls placement. `required` controls whether a missing tool
fails the assessment. If ExSlop is absent, the report shows the reason.

```console
  FAIL  ExSlop  Required dependency ex_slop is missing in the active Mix environment
```

The CI command returns a failure status. Plumbline does not install anything.
Once the dependency is available, the same step runs the selected ExSlop
rules. A configuration that both requires and disables a step is invalid.

### Validate optional tools

Plumbline checks setup before each enabled step. Run `--setup` to inspect
the active Mix environment without running tests, benchmarks or analysis.
These are proposed Plumbline conventions. Projects can override the paths.

```console
$ mix plumbline --setup
READY  ex_slop      10 rules available
FAIL   benchee      No scripts found in test/bench/*_bench.exs
FAIL   reach        Required dependency missing
```

| Condition | Result |
| --- | --- |
| Optional dependency absent or explicitly disabled | Omit the step. |
| Required dependency missing or disabled | Fail setup and CI. |
| Installed but unavailable in the selected environment, invalid settings or missing required inputs | Fail setup for that step. Name the missing input and show the expected location. |
| Tool available and settings valid | Report `READY`. Only a completed check can report `PASS`. |

Verify the dependency, supported version, available modules or tasks and
effective settings. Accept tool defaults where valid. Never install a
package, change configuration, upload coverage or rewrite source.

| Tool | Where Plumbline looks and what it validates |
| --- | --- |
| Credo extensions | Check that each selected rule module loads and that overrides name real rules. |
| ExDNA and Reach | Check the source paths, duplication limits and configured architecture rules. |
| Covenant | Check obligations in `contracts/` and linked tests in `test/contract/`. |
| StreamData, PropCheck and Hegel | Find property tests in `test/property/`. Report the failing property, reduced input and replay details when available. |
| Benchee | Find `test/bench/*_bench.exs` scripts and their configured limits. Keep benchmark output in `cover/bench/`. |
| Burnish | Verify the comparison tool and its prerequisites. Use comparison mode only. |
| Lynx | Check the verifier and project targets under `test/verification/`. Report missing prerequisites separately from failed verification. |

Native Mix supplies the coverage result. ExCoveralls can export data for other tools. Reuse property results
from the current ExUnit run when available. Never count an empty selection
as a successful test run.

For example, a project can keep benchmarks in a different folder.

```elixir
[
  benchee: [inputs: "benchmarks/*_bench.exs"]
]
```

Use `mix plumbline --setup --only benchee` to check discovery. Use
`mix plumbline --only benchee` to run the benchmarks. A timing failure
should include the scenario, measured value and configured limit.

### Initialize optional tools

A separate, explicit setup command can create starter files for a selected
tool. These paths are proposed Plumbline conventions.

```sh
mix plumbline.init benchee
mix plumbline.init lynx
```

Create a benchmark example in `test/bench/` or a verification example in
`test/verification/`. Preserve existing files. Report missing dependencies
and the next setup check. Examples alone do not establish a passing result.
