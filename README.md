# Plumbline

Give your coding agent a quality standard for your Elixir package.
Plumbline shows where you are on the quality ladder and what to fix next.
You decide which gains CI must protect.

The 1.0 candidate can also check supplied facts without Mix. See
[the assessment API](guides/overview.md#assess-supplied-facts),
[the 46 GitHub checks](guides/overview.md#assess-a-github-snapshot) and
[the migration guide](guides/overview.md#migrate-from-the-09-project-api).

## Start with a coding agent

Paste this into Claude Code, Codex, or another coding agent in your project.

> Install Plumbline for dev and test. Run `mix plumbline.init` and interview me.
> Ask one question at a time. Offer a plan or one repair
> with tests. Wait for my choice. Leave the quality lock to me.

The agent asks about your priorities, your coverage target when applicable,
and whether you want a plan or one verified repair. No agent skill is required.

The [interview task](guides/getting-started.md#interview) gives the agent
questions based on local results. It does not run tests or edit files.

## The quality ladder

Start at Build. Each level requires all the checks below it.

```text
5  Type checked   Dialyzer passes with no unused filters
4  Documented     Complete docs, specs and struct types
3  Tested         Tests pass and line coverage meets your target
2  Readable       Strict Credo and Plumbline rules pass        ← Measured
1  Build          Clean build, formatting and dependencies     ← Protected
```

**Measured** is the highest level your code meets today.
**Protected** is the minimum level you have locked for CI.

In this example, the package reached **Readable**. If a change breaks a
Credo rule, the package drops to **Build**. CI can still pass. Lock **Readable**
to make that regression fail CI.

You can also pass a higher check early. A package with 95% coverage and
a failing Credo check stays at Build until it meets Readable.

## Install

For the published 0.9 series, use Elixir 1.20 or a later 1.x release. Add this dependency
to `deps/0` in `mix.exs`.

```elixir
{:plumbline, "~> 0.9.0", only: [:dev, :test], runtime: false}
```

```sh
mix deps.get
mix compile
mix plumbline
```

## Inspect the gaps

Run `mix plumbline.climb --limit 1` to see the first repair.
For example, a package with 43 of 50 lines covered might show this result.

```text
Protected  Build
Measured   Readable · 86.0% coverage
Available  Readable · mix plumbline.lock

Next repairs (1 of 1)
  1. Tested · Raise coverage from 86.0% to at least 90%.
```

**Available** shows a stronger level you can lock now. You can protect
Readable while you work toward Tested. The default coverage target is 90%.

Ask your agent to run `mix plumbline --only coverage`, find an untested
branch and add a test for the behavior you expect. In this example,
covering two more lines brings the package to 45 of 50, or 90%.
Run `mix plumbline.ci` again to verify the result.

## Add a business rule to the climb

Write the rule in `test/plumbline/behavior/subscription.feature`.
Use a stable ID for the requirement and another ID for each scenario.

```gherkin
@obligation:BR-001
Feature: An expired account cannot claim new work

  @scenario:prevent-new-claims
  Scenario: Prevent a new claim
    Given the subscription has expired
    And a signal is available
    When an agent requests a claim
    Then the service rejects the request
    And the signal stays available
```

Run `mix plumbline.ci`, then `mix plumbline.climb`. If the test is missing,
the repair identifies `BR-001/prevent-new-claims`. Bind the complete
scenario to an ExUnit test in `test/plumbline/behavior/subscription_test.exs`.
This example assumes the application provides `Subscription.claim/2`.

```elixir
defmodule SubscriptionTest do
  use ExUnit.Case

  @tag obligation: "BR-001", scenario: "prevent-new-claims"
  test "an expired account cannot claim available work" do
    assert {:denied, :available} = Subscription.claim(:expired, :available)
  end
end
```

Run the scenarios from Mix. Plumbline reads the feature in Elixir. ExUnit
runs each tagged test. You need no extra dependency or step definitions.

```sh
mix plumbline.behavior
mix plumbline.behavior --feature subscription
mix plumbline.behavior --scenario prevent-new-claims --agent
```

Run `mix plumbline.ci` again to update the climb. Use
`mix plumbline --report` to see the results at any quality level.
An agent can read the next case and its focused command with
`mix plumbline.climb --agent --limit 1`. This also works with named
cases in `standard.exs`. Add `@covers:ID` only if reviewers need a
Given/When/Then description. ExUnit supplies the assertions in both cases.
Plumbline uses this format for its own proofs. Try
`mix plumbline.behavior --feature proofs` in this repository.
See [Gherkin features](guides/contracts.md#gherkin-features) for the syntax
and approval rules.

### Keep a change within scope

Use a [product boundary](guides/contracts.md#product-boundaries) when a
passing feature could still do harm. Give a `must_not` requirement a reason
and a named test. Use an `Exclusion` for work the product leaves to its host.
Both stay visible in `mix plumbline.climb --agent --limit 1` after CI passes.
An exclusion needs human judgment even if its dependency check is clear.

## Protect an improvement

Preview the minimum you want. Write the lock only when you approve it.

```sh
mix plumbline.lock --through readable
mix plumbline.lock --through readable --write
```

Review `test/plumbline/standard.lock` in Git. It takes effect locally
as soon as you write it. [Set up CI](guides/ci-and-locks.md) to run
`mix plumbline.ci` and compare the proposed lock with the approved version.

Without a lock, CI requires every enabled check. With a lock, higher
ladder checks are advisory. Independent checks, such as public API and
behavior contracts, remain required at every level. A failing test during
coverage blocks CI even if the coverage target is advisory.

`mix plumbline.climb` shows the saved CI verdict and puts required repairs
before work on higher levels. For Credo, it shows up to five files by
default, with a rule, location and count for each. Use `--limit N` to
change the batch size.

[Getting started](guides/getting-started.md) · [Compare agent changes](guides/tune.md) ·
[Protect contracts](guides/contracts.md) · [CI and locks](guides/ci-and-locks.md)

## Current command reference

| Goal | Command |
| --- | --- |
| Start an agent interview | `mix plumbline.init` |
| Measure the package | `mix plumbline` |
| Read the last assessment | `mix plumbline --report` |
| List up to five repairs | `mix plumbline.climb` |
| Read one repair as JSON | `mix plumbline.climb --agent --limit 1` |
| Challenge a passing feature | `mix plumbline.challenge BR-001 --module Subscription` |
| Measure all checks and enforce the required standard | `mix plumbline.ci` |
| Skip advisory checks when CI runs tests separately | [`mix plumbline.ci --required`](guides/ci-and-locks.md#run-only-required-checks-on-pull-requests) |
| Preview the highest level you can protect | `mix plumbline.lock` |

<details>
<summary>Checks, settings and plugins</summary>

### Quality steps

Build requires compilation without warnings, correct formatting, no unused
lock entries and no compile-connected cycles. See the [quality ladder](docs/quality-ladder.md)
for the checks at each level.

### Credo rules

Readable uses `mix credo --strict` with your project rules and a separate
[Plumbline rule set](docs/credo.md). Its default file limit is 1,500 lines.
Files with a first-line `# @generated` header are exempt from that limit.

### Override defaults

Set your coverage target in `.plumbline.exs` in the project root.

```elixir
[coverage: [threshold: 95]]
```

A lower setting cannot reduce an approved minimum.

### Evidence and stale results

If the code or settings change, run `mix plumbline.ci` again before using
`climb` or previewing a lock. See [assessment details](docs/reference/assessment.md).

### Capture a public API

Run `mix plumbline.api.generate MyPackage` for one public module.
[Review the generated declarations](guides/contracts.md#protect-a-public-api)
before you protect them.

### Define required behavior

[Declare a requirement](guides/contracts.md#declare-a-requirement) and tag
the ExUnit tests that prove it. Plumbline also reads [Covenant declarations](guides/contracts.md#migrate-from-covenant).

### Defect detection

After CI passes, use `mix plumbline.climb --agent --limit 1` to read
`proof_strength`. A passing test can miss a change to the implementation.
Run the challenge listed for the obligation. For a standalone feature,
choose the module that the test calls.

```sh
mix plumbline.challenge BR-001 --module Subscription
mix plumbline.climb --agent --limit 1
```

A surviving change can give the challenge exit code 1. Read the climb
even then. It shows the missed change and the proof to review. After a
test edit, repeat CI and the challenge. [Compare the same changes](guides/contracts.md#improve-a-passing-proof).
The challenge is advisory. CI and the climb never start it.

For a long list of survivors, read `proof_strength[].triage`. Start with
functions the proofs called. Repeat the challenge with
`--control test/subscription_test.exs` to check which changes other tests
detect. Those tests earn no credit for the feature. [Stop for review](guides/contracts.md#decide-when-to-stop)
when you cannot show a broken promise without adding a new rule.

For example, a delivery test passed at $60. It missed a change that
charged a fee at the $50 cutoff. Here is part of the output from
`mix plumbline.climb --limit 1` in the [delivery trial](guides/contracts.md#improve-a-passing-proof).

```text
CI         PASS

Next repairs (1 of 5)
  1. Advisory · order.I2/fee missed m003 at lib/delivery.ex:2:34 (`>=` → `>`). Check supported input forms for the same promised result. …

Proof strength (advisory)
  order.I1 · module · Returns · 5 killed, 0 survived, 0 timed out, 0 invalid
    order.I1/deadline · 5 detected · 5 unique
  order.I2 · module · Delivery · 5 killed, 5 survived, 0 timed out, 0 invalid
    order.I2/fee · 5 detected · 5 unique
    Open survivors by function · 5 called, 0 uncalled, 0 unknown · other tests unmeasured
```

The agent added checks at $49 and $50. The same challenge then showed
this result.

```text
  order.I2 · module · Delivery · 10 killed, 0 survived, 0 timed out, 0 invalid
    order.I2/fee · 10 detected · 10 unique
```

If the original test is protected, [add a separate test](guides/contracts.md#strengthen-a-protected-case)
with the same case ID. Keep the approved test and the lock intact.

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

### Add a project plugin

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

### Write a plugin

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

</details>

The mutation operators and parts of the runner are adapted from
[Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543).
See the [MIT notice](LICENSES/Covenant-MIT.txt) for attribution and terms.

[Contributor docs](docs/README.md) · [License](LICENSE)
