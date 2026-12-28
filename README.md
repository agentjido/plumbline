# Plumbline

Plumbline checks an Elixir project against a standard you choose. Run
`mix plumbline` locally and in CI. Run `mix plumbline.climb` to see what
to fix next and how to verify the change.

CI enforces **requirements**. **Goals** are advisory. For example, the
Jido standard requires 90% line coverage and sets a goal of 95%. At 92%,
coverage passes and climb can still recommend tests for uncovered lines.

## Start with a coding agent

After [installation](#install), load the [Plumbline skill](skills/plumbline/SKILL.md)
from `deps/plumbline/skills/plumbline/SKILL.md` in your agent, or give
your agent this instruction in the project root.

> Run `mix plumbline.climb --compact --limit 1`. If `passed` is true,
> report any remaining goal and stop. Otherwise, read the first gap
> and use its `prompt` to fix the cause. Preserve the
> standard and existing assertions. Run the command in `verify`, then
> run `mix plumbline`. Report what changed and what still fails.

Plumbline supplies the prompt and command arguments. The agent makes the
change. You can also [assess facts you already have](guides/overview.md#assess-supplied-facts)
with `Plumbline.assess/3` without running Mix.

## Install

Add the release candidate to `deps/0` in `mix.exs`.

```elixir
{:plumbline, "1.0.0-rc.3", only: [:dev, :test], runtime: false}
```

RC1 requires Elixir 1.20. This checkout and RC2 support Elixir 1.18 and
later 1.x releases. To test a local checkout before publication, replace
the version string with `path: "../plumbline"`.

```sh
mix deps.get
mix compile
mix plumbline
```

For the published 0.9 package, use the [0.9 documentation](https://hexdocs.pm/plumbline/0.9.0/).
To adopt this checkout, follow the [migration guide](guides/overview.md#migrate-from-the-09-project-api).

To work on Plumbline itself, follow the [contributor setup](AGENTS.md#set-up-the-test-environment).
The project's own law tests use Lean and Lake. A consumer can use the
standard checks without installing either tool.

## Override defaults

With no configuration, Plumbline compiles with warnings as errors, checks
formatting and runs ExUnit. To use the Jido standard,
put this list in `.plumbline.exs` at the project root.

```elixir
[:jido]
```

[Jido](guides/getting-started.md#use-the-jido-standard) adds coverage,
Credo, Dialyzer, dependency checks, documentation and public API contracts.
It requires a `usage-rules.md` file with a title and a populated section.
Include that file in the package file list in `mix.exs`. To raise the
minimum coverage, use `[jido: [coverage: 95]]`.

Coverage excludes modules compiled from `test/support/` and honors the
project's `test_coverage[:ignore_modules]`. Doctor checks documentation on
public modules and their public functions. It checks typespecs and struct
types in both public and hidden modules.

Jido suggests a first behavior contract. Once you declare a contract,
its tests must run and pass. Jido checks each Gherkin scenario and each
numbered lesson in the same ExUnit run. Select `:mutation` and `:llm` separately
to include saved evidence for those checks.

Plumbline also forbids a direct dependency on Covenant and requires
[scenario counts](guides/getting-started.md#share-test-evidence) in its
measurement tests. These two rules are local to this repository.

A trusted `.plumbline.exs` file returns a nonempty list. It replaces the
application default. If the file is absent, you can set
`config :plumbline, default: :jido` in `config/config.exs`.
The literal `:plumbline_default` always expands to `[:compile, :format, :test]`.

<a id="run-six-independent-steps"></a>

### Combine checks

To keep the three default checks and add three documentation checks, use
this list instead of `[:jido]`.

```elixir
[
  :plumbline_default,
  {:doctor, only: [:specs]},
  {:package_rules, only: [:guides]},
  {:inventory, only: [:usage_rules]}
]
```

You can also name groups, for example `[build: [:compile, :format], suite: [:test]]`.
A reusable standard is a module whose `checks/1` returns a list.
See [individual checks and reusable standards](guides/getting-started.md#select-individual-checks).

Put each prerequisite before the check that needs it. Plumbline rejects a
missing or misplaced prerequisite before it runs a command. If a prerequisite
fails or has no usable evidence, Plumbline skips the dependent check and
continues with independent checks.

To check test hygiene, use `[jido: [test_hygiene: true]]`. This adds three
[local rules](docs/credo.md#check-test-hygiene) to the advisory Credo pass.
You can also [check isolation and compare fixed seeds](guides/getting-started.md#check-isolation-and-compare-fixed-seeds)
during assessment. Only configured reliability seeds start extra runs.

## Inspect the gaps

Run `mix plumbline.climb --limit 1` for the first available action.
Climb lists requirements before goals and keeps declaration order in
each group. It waits for unmet prerequisites and combines repeated
recommendations before applying the limit.

With Jido, 43 covered lines out of 50 give 86% coverage. To reach 90%,
you need to cover two more lines. Climb points to uncovered ranges.
After adding tests, run `mix plumbline --only coverage` to check the result.

With `--agent`, `checks` contains the measurements and evidence. Each entry in
`gaps` includes a short `next_step`, an agent `prompt` and a `verify`
argument list. A check can be `met`, `drift` or `unknown`. Investigate
missing evidence before changing the implementation.

## Current command reference

| Task | Command |
| --- | --- |
| Run the full standard locally or in CI | `mix plumbline` |
| Get the assessment as JSON | `mix plumbline --agent` |
| Verify a configured check and its prerequisites | `mix plumbline --only credo` |
| Check isolation in one normal test run | `mix plumbline --only test_isolation` |
| Compare the configured ExUnit seeds | `mix plumbline --only test_reliability` |
| Compare the standard with the base branch | `mix plumbline.ratchet --base origin/main --pr 42` |
| List available actions | `mix plumbline.climb` |
| Get one action and the summary as JSON | `mix plumbline.climb --compact --limit 1` |
| Get one action and all measurements as JSON | `mix plumbline.climb --agent --limit 1` |
| Repeat the assessment before listing actions | `mix plumbline.climb --fresh` |
| Include saved Jido reviews for one climb | `mix plumbline.climb --with-llm` |
| Inspect saved reviews without running the suite | `mix plumbline.climb --with-llm --only llm --compact` |
| Check the reference implementation without a model | `mix plumbline.llm custom_plugin` |
| Preview a review question and its source files offline | `mix plumbline.llm jido_docs` |
| Run and check all 11 questions in three authorized sessions | `mix plumbline.llm --all --live NEW_DIR --provider amp` |
| Replay three saved reviews offline | `mix plumbline.llm --all --replay DIR` |
| Run one authorized review with Amp | `mix plumbline.llm jido_docs --provider amp --live NEW_DIR` |
| Check citations in saved review answers | `mix plumbline.llm jido_docs --replay DIR` |
| Confirm a reproduced finding | `mix plumbline.llm jido_docs --confirm ID --reason TEXT` |
| Close a verified fix | `mix plumbline.llm jido_docs --resolve ID --reason TEXT` |
| Dismiss a false positive | `mix plumbline.llm jido_docs --dismiss ID --reason "Example passes"` |
| Score reviewed Elixir answers in separate BEAMs | `mix plumbline.llm custom_plugin --replay DIR` |
| Find recurring failures in a replay report | `mix plumbline.llm custom_plugin --diagnose REPORT` |
| Compare results by model and documentation | `mix plumbline.llm custom_plugin --compare BASE CANDIDATE` |
| Check results for a held-out task | `mix plumbline.llm custom_plugin --validate BASE CANDIDATE --prompt beginner` |
| Inspect the mutation candidates in this checkout | `mix plumbline.mutate measurement --list` |
| Run the Measurement mutation tests | `mix plumbline.mutate measurement` |
| Check one change without replacing the full report | `mix plumbline.mutate measurement --only m001` |
| Save verified groups and export test credit | `mix plumbline.mutate measurement --checkpoint --out tmp/measurement.json` |

[CI](guides/ci-and-locks.md) uses the exit status of `mix plumbline`.
A pass returns 0. An unmet requirement or missing required evidence
returns 1. Goals are advisory. A lesson the project
[skips on this platform](guides/getting-started.md#share-test-evidence)
reports as skipped and does not fail the run. A completed climb returns 0 in either case.
Use `--help` or `-h` with each command for all options.

### Evidence and stale results

A full assessment saves its report under `Mix.Project.manifest_path()`
in `plumbline/assessment.json`. Climb reuses a matching local report.
If the report is missing or stale, climb runs the checks. A change to any
root file, `.github`, `PATH`, the locale or a Mix, Erlang, Elixir, Hex or
version manager variable makes the report stale. Use `--fresh` after
other tool or environment changes, such as a variable your tests read.

Both commands accept `--only` with a configured check ID, unique suffix
or built-in plugin name. A focused run collects fresh evidence and leaves
the full report unchanged. Run `mix plumbline` after a repair to check
the whole project. For example, a passing scenario alone cannot establish
that the full test suite passed.

## Check contracts and tests

### Capture a public API

Select `:public_api` to find changed declarations and public modules
without contracts. Jido already includes this check. Write the reviewed
declarations in an ExUnit test with `use Plumbline.APICase`.
Use `internal` for a hidden module and `@deny` for forbidden exports,
including functions with hidden documentation. See the
[API example](guides/getting-started.md#review-the-public-api).

### Require a test suite

One ExUnit run can supply the test result, line coverage, named suites,
behavior contracts and executable examples. This example requires two
passing tests tagged `:cart` and a test for the empty cart.

```elixir
[
  :plumbline_default,
  {:test_suite, cart: [tag: :cart, min: 2]},
  {:behavior, requirements: ["empty cart"]}
]
```

Every selected test must pass. Skipped and excluded cases cannot satisfy
the selection. Coverage, suites, behavior and executable examples all
require `:test`. For example, `mix plumbline --only behavior` runs ExUnit
once. A failure elsewhere in the suite blocks the behavior check. The
test result retains the individual case outcomes.

### Define required behavior

If your project provides `Cart.total/1`, put these tests in
`test/cart_test.exs`. Both count toward the cart selection. The first
test also verifies the named requirement.

```elixir
defmodule CartTest do
  use Plumbline.BehaviorCase, async: true
  @moduletag :cart

  requirement "empty cart" do
    assert Cart.total([]) == 0
  end

  test "sum item prices" do
    assert Cart.total([3, 4]) == 7
  end
end
```

For Gherkin, put a `.feature` file under `features/` or `test/`. Use the
exact feature and scenario titles in the `scenario` test. Plumbline reads
the steps as text. ExUnit runs the assertions. See
[behavior contracts and examples](guides/getting-started.md#share-test-evidence).

### Defect detection

Run `mix plumbline.mutate measurement` in this checkout to compare ExUnit
and Lynx results for one changed expression at a time. For a new target, set `sites: :auto` to find
changes with 13 operators. The report lists the tests and requirements
that detect each change. Review each surviving change. A rejected proof alone does not establish a defect.
The optional `:mutation` check reads [saved results](guides/getting-started.md#test-a-mutation).
Assessment and climb never start a mutation run.

### Ask for a review

Keep `[:jido]` in `.plumbline.exs` and run `mix plumbline` in CI.
`mix plumbline.climb --with-llm` adds [11 advisory questions](guides/getting-started.md#review-a-question)
to this climb only. It reads saved evidence. Missing reviews stay unknown.
Add `--only llm` to skip unrelated checks.

Preview the sources with `mix plumbline.llm jido_consumer`, `jido_design`
and `jido_correctness`. With approval for three model sessions, run
`mix plumbline.llm --all --live NEW_DIR --provider amp` once outside CI.
Choose a new private directory. Only `--live NEW_DIR` starts sessions.
Use `--all --replay DIR` to check the saved replies offline.

For permanent review goals, include `:jido_llm` in the standard or select
individual questions with `[llm: [targets: ["jido_accuracy", "jido_test_quality"]]]`.

Add a package question in `test/plumbline/evals/NAME/question.md` and select it with
`[llm: [targets: ["NAME"]]]`.
Plumbline [checks citations](guides/getting-started.md#review-a-question)
in saved answers. A partial review stays unknown. Climb still shows
its cited findings and puts confirmed issues first among reviews. Verify each
claim and [record the decision](guides/getting-started.md#review-individual-findings)
in the local Mix manifest.

### Test the documentation with a consumer task

The optional `:llm` plugin reads [saved trial results](guides/getting-started.md#test-a-consumer-task).
Each complete implementation must pass all the acceptance tests. For these tasks, only
`mix plumbline.llm NAME --live NEW_DIR` calls a model. Review saved Elixir
answers before replay. Each runs with your OS permissions in a fresh BEAM.

### Check optional tools

- Select `:credo` for strict project rules or `:plumbline_credo` for the
  [curated rules](docs/credo.md). Select both to run both sets.
- Use `:inventory` to check for load tests and benchmarks. Use
  `:performance` for [timings from explicit test runs](guides/getting-started.md#measure-load-tests-and-benchmarks).
- Select `:github` or `:http` for [remote checks](guides/getting-started.md#read-remote-evidence).
  The default and Jido standards use local checks. The GitHub plugin uses
  `gh` for [read-only requests](guides/github.md).

## Add a project plugin

Select the module in `.plumbline.exs`. Plumbline runs each provider once
for each set of options. Two providers cannot supply the same fact.

### Write a plugin

For a simple Mix command, implement [Plumbline.Plugin](lib/plumbline/plugin.ex).
This example assumes the project has ExDoc. Save it in
`test/plumbline/checks/docs.exs`, next to the package contracts, mutations
and evaluations.

```elixir
defmodule MyProject.Docs do
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command}

  @impl true
  def check, do: Check.new!(:required, "docs", equals: 0)

  @impl true
  def command, do: Command.mix(~w(docs --warnings-as-errors))
end
```

Load the module and select it in `.plumbline.exs`. Plumbline neither
creates nor discovers this directory. Existing `checks/` paths keep working.
To move one, move the file and update its `Code.require_file/2` path.

```elixir
Code.require_file("test/plumbline/checks/docs.exs", __DIR__)
[:plumbline_default, MyProject.Docs]
```

### Share one observation

Put this example in `.plumbline.exs`. Replace the sample reader with your
own function. The plugin reads the queue once for both goals. With 12 jobs
waiting and no retries, only the waiting goal drifts.

```elixir
defmodule MyProject.Queue do
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Plugin}

  @impl true
  def check do
    [
      Check.new!(:goal, "queue.waiting", max: 10),
      Check.new!(:goal, "queue.retries", max: 0)
    ]
  end

  @impl true
  def options!(opts) do
    opts = Keyword.validate!(opts, [:read])
    unless is_function(opts[:read], 0), do: raise(ArgumentError, "expected a reader")
    opts
  end

  @impl true
  def observe(keys, opts) do
    case opts[:read].() do
      {:ok, %{waiting: n, retries: r}} when is_integer(n) and n >= 0 and is_integer(r) and r >= 0 ->
        Plugin.result(keys, {:ok, %{"queue.waiting" => n, "queue.retries" => r}})

      _ ->
        Plugin.result(keys, {:error, "Missing or invalid queue counts."})
    end
  end

  @impl true
  def recommend(%{status: :unknown}), do: "Restore the queue metrics and check both counts."
  def recommend(%{fact: "queue.waiting"}), do: "Check whether the workers are running."
  def recommend(%{fact: "queue.retries"}), do: "Inspect the errors on retried jobs."
end

reader = fn -> {:ok, %{waiting: 12, retries: 0}} end
[:plumbline_default, {MyProject.Queue, read: reader}]
```

A plugin returns one check or a list from `check/0`. Use `checks/1` to
compose a reusable standard. Declare plugin options in `options!/1`.
Plumbline passes the requested fact names first and the merged options
second to `observe/2`. `Plugin.result/2` returns `{facts, options}` and limits
the result to those names. A failed read gives each requested fact an
`unknown` result.

For climb, match `status: :unknown` first. Match the remaining rows by
`fact`, since `id` includes the standard name. Return a string or
`{next_step, verification_args}` from `recommend/1`. Use `prompt/1` for
[custom agent instructions](guides/getting-started.md#verify-a-repair).

## Components

| Component | Owner | Responsibility |
| --- | --- | --- |
| [Core](guides/overview.md) | Mike Hostetler | Assess facts and order gaps. |
| [Project and CLI](guides/getting-started.md) | Mike Hostetler | Select checks, collect evidence and report results. |
| [Contracts](guides/contracts.md) | Mike Hostetler | Compare declarations with the public API and test results. |
| [GitHub](guides/github.md) | Mike Hostetler | Read repository settings. |

## Credits and license

The mutation operators and parts of the runner are adapted from
[Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543).
See the [MIT notice](LICENSES/Covenant-MIT.txt) for attribution and terms.

[Contributor instructions](AGENTS.md) · [Contributor docs](docs/README.md) · [License](LICENSE)
