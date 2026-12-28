# Plumbline

[![Hex.pm 1.0.0-rc.3](https://img.shields.io/badge/hex-v1.0.0--rc.3-7952b3.svg)](https://hex.pm/packages/plumbline/1.0.0-rc.3)
[![HexDocs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/plumbline/1.0.0-rc.3/)
[![CI](https://github.com/agentjido/plumbline/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/agentjido/plumbline/actions/workflows/ci.yml)
[![License](https://img.shields.io/hexpm/l/plumbline.svg)](LICENSE)
[![Jido Ecosystem](https://img.shields.io/badge/ecosystem-jido.run-0ea5e9.svg)](https://jido.run/ecosystem)
[![Discord](https://img.shields.io/badge/discord-join-5865F2.svg?logo=discord&logoColor=white)](https://jido.run/discord)

**Plumbline checks your Elixir project against a written standard and tells you what to fix next.**

[Install](#installation) · [Standards](#standards) · [All checks](#assessments) · [Climb](#climb) · [Reference](#reference)

## Why Plumbline?

If a pull request deletes the only test for expired coverage readings, every remaining test can still pass.

Plumbline keeps the [requirement](test/plumbline/features/assessment.feature) separate from the test. Its [standard](.plumbline.exs) requires a passing test for each declared scenario. CI catches the missing test.

## Installation

Use Elixir 1.18 or later in the 1.x series. For the published release, add this dependency to `deps/0` in `mix.exs`.

```elixir
{:plumbline, "1.0.0-rc.3", only: [:dev, :test], runtime: false}
```

This README describes the [changes since RC3](guides/overview.md#migrate-from-100-rc3). To try them, check out Plumbline next to your project and use this dependency instead.

```elixir
{:plumbline, path: "../plumbline", only: [:dev, :test], runtime: false}
```

```sh
mix deps.get
mix compile
mix plumbline
```

## Standards

The **basic standard** (`:plumbline_default`) needs no configuration.
It compiles with warnings as errors, checks formatting, and runs ExUnit.
For package checks and line coverage, use the [Jido standard](#use-the-jido-standard).

### Override defaults

Set the standard in `.plumbline.exs` at the project root. Your list replaces the default. This example adds strict Credo checks.

```elixir
[:compile, :format, :test, :credo]
```

The shorthand is `[:plumbline_default, :credo]`.

### Use the Jido standard

Put `[:jido]` in `.plumbline.exs` to use [Jido’s package checks](guides/getting-started.md#use-the-jido-standard).

[Plumbline’s own configuration](.plumbline.exs) extends Jido with two rules. It forbids a direct dependency on Covenant and checks scenario counts in the Measurement test suite.

## Assessments

Each check has one rule. Under `[:jido]`, 90% line coverage passes with no gap.
To require 95%, set `[jido: [coverage: 95]]` in `.plumbline.exs`.

- **Met** means the result satisfies the rule.
- **Drift** means the result falls outside the rule.
- **Unknown** means the evidence is missing, invalid or expired.
- **Skipped** means the check does not apply on this platform.

CI fails on unknown results and drift without an active exception. Saved model reviews are informational.

Each [plugin](lib/plumbline/config.ex) supplies one or more checks. A dash means the standard omits that plugin. Add `[:jido, :plumbline_credo, :ex_dna]` to require both extra checks.

| Plugin | What it checks | Basic | Jido |
| --- | --- | --- | --- |
| [`:compile`](guides/getting-started.md#select-checks) | Compilation with warnings as errors | Required | Required |
| [`:format`](guides/getting-started.md#select-checks) | Formatting with `mix format --check-formatted` | Required | Required |
| [`:test`](guides/getting-started.md#share-test-evidence) | ExUnit results. Jido also measures line coverage | Required | Required |
| [`:unused_deps`](lib/plumbline/plugins/mix/unused_deps.ex) | Unused entries in `mix.lock` | — | Required |
| [`:xref`](lib/plumbline/plugins/mix/xref.ex) | Dependency cycles that involve compilation | — | Required |
| [`:credo`](lib/plumbline/plugins/mix/credo.ex) | Strict Credo checks with project rules | — | Required |
| [`:dialyzer`](lib/plumbline/plugins/mix/dialyzer.ex) | Type errors and unused warning filters | — | Required |
| [`:public_api`](guides/contracts.md#protect-a-public-api) | Compiled exports and specs against API contracts | — | Required |
| [`:behavior`](guides/contracts.md#verify-behavior) | Passing tests for declared requirements and scenarios | — | Required for declared behavior |
| [`:package_rules`](guides/getting-started.md#select-individual-checks) | ExDoc module groups, guides, navigation and examples | — | Required |
| [`:doctor`](guides/getting-started.md#select-individual-checks) | Module and function docs, typespecs and struct types | — | Required |
| [`:inventory`](guides/getting-started.md#select-individual-checks) | Usage rules, components, load tests and benchmarks | — | Usage rules only |
| [`:plumbline_credo`](docs/credo.md) | Plumbline’s own Credo rules | — | — |
| [`:ex_dna`](lib/plumbline/plugins/mix/ex_dna.ex) | Duplicate code blocks | — | — |
| [`:reach`](lib/plumbline/plugins/mix/reach.ex) | Module boundaries in `.reach.exs` | — | Required with `.reach.exs` |
| [`:examples`](guides/getting-started.md#use-the-jido-standard) | Passing tests for numbered lessons | — | Required for numbered lessons |
| [`:dependencies`](guides/getting-started.md#forbid-direct-dependencies) | Forbidden direct dependencies | — | — |
| [`:test_suite`](guides/getting-started.md#share-test-evidence) | Test files and scenario counts for named suites | — | — |
| [`:test_evidence`](guides/getting-started.md#check-isolation-and-compare-fixed-seeds) | Test cleanup and consistent results across fixed seeds | — | — |
| [`:performance`](guides/getting-started.md#measure-load-tests-and-benchmarks) | Time limits for load tests and benchmarks | — | — |
| [`:http`](guides/getting-started.md#read-remote-evidence) | HTTP status, latency, headers and JSON | — | — |
| [`:github`](guides/github.md) | GitHub repository settings and branch protection | — | — |
| [`:mutation`](guides/getting-started.md#test-a-mutation) | Saved mutation results and surviving changes | — | — |
| [`:llm`](guides/getting-started.md#review-a-question) | Saved model reviews and consumer trial results | — | — |

<a id="inspect-the-gaps"></a>

## Climb

In [Plumbline’s assessment test](test/plumbline/contracts/assessment/scenario_apply_the_configured_minimum_test.exs), the same 90% reading passes at a 90% minimum and falls five points short at a 95% minimum.

```sh
mix plumbline.climb --limit 1
```

Climb lists unmet checks in declaration order and suggests how to verify a fix.
It makes no repairs. A completed climb exits zero even if a requirement fails.

If Jido reports a coverage gap, add tests, check coverage, then run the full assessment.

```sh
mix plumbline --only coverage
mix plumbline
```

## Ratchet

Lowering a project’s coverage minimum from 95% to 90% can turn a failure into a pass.
The [ratchet](guides/ci-and-locks.md#ratchet-the-standard-against-the-base-branch) compares requirements and API contracts with the base commit. It rejects this change without explicit approval.

```sh
mix plumbline.ratchet --base origin/main
```

If a PR includes an approval record, add `--pr NUMBER` to check it against the proposed changes.

<a id="defect-detection"></a>

## Mutation testing

Mutation testing changes the code and checks that a test fails.
Plumbline rejects a coverage reading at or after expiry. This
[change](test/plumbline/counterexamples/expiry.json) lets the reading
pass at the exact deadline.

```diff
- DateTime.compare(at, expiry) != :lt
+ DateTime.compare(at, expiry) == :gt
```

Follow [contributor setup](AGENTS.md#set-up-the-test-environment).
Review the change first. Plumbline runs it in a copy with your permissions.

```sh
mix plumbline.mutate --spec assessment \
  --counterexample test/plumbline/counterexamples/expiry.json
```

The result is `detected`. The assertion fails at expiry. A `survived` result means the test accepted the wrong behavior.

## BDD and specifications

### Try Plumbline on itself

The [written spec](test/plumbline/specs/assessment.md) defines the behavior.
The [Gherkin feature](test/plumbline/features/assessment.feature) gives
concrete examples. The [ExUnit test](test/plumbline/contracts/assessment/scenario_reject_an_expired_reading_test.exs)
uses the same feature and scenario titles and checks the results.

```gherkin
Scenario: Reject an expired reading
  Given a coverage reading of 100 percent with an expiry time
  When the assessment runs one second before expiry, at expiry and one second later
  Then coverage passes before expiry
  And coverage is unknown and CI fails at and after expiry
```

The first check rules out code that rejects every dated reading.
The last check rejects stale data. Drop the middle check and both
versions of the [expiry rule](lib/plumbline/result.ex) pass.

Run `mix test test/plumbline/contracts` for all [five specs](test/plumbline/specs). See [how to add a spec](guides/getting-started.md#add-a-spec-to-another-package).

## Coding agents

Give an [agent](skills/plumbline/SKILL.md) one gap and its verification
command. Then preview the review question or the assessment scenarios.
These commands run without a model.

```sh
mix plumbline.climb --agent --limit 1
mix plumbline.llm assessment_alignment
mix plumbline.llm --climb --spec assessment
```

A reviewer can suggest a missed case. Verify it with a test.
An [explicit live climb](guides/getting-started.md#run-a-bounded-codex-climb)
uses Jido Harness to send selected files to Codex and can incur charges.
Plumbline tests each edit in a copy. The scenario and all previously
passing tests and required checks must pass. On retry, Codex gets the
rejected edit and failure details and starts from the last accepted copy.

<a id="add-a-project-plugin"></a>

## Plugins

Implement [Plumbline.Plugin](lib/plumbline/plugin.ex) to run a command or [collect several measurements](guides/sources.md) at once.

<details>
<summary>Require a successful ExDoc build</summary>

Save this module in `test/plumbline/checks/docs.exs` in a project with ExDoc.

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

Load the module and select it in `.plumbline.exs`.

```elixir
Code.require_file("test/plumbline/checks/docs.exs", __DIR__)
[:plumbline_default, MyProject.Docs]
```

</details>

<details>
<summary>Run two checks with one queue reading</summary>

Put this in `.plumbline.exs`. Replace the sample reader with your own function.

```elixir
defmodule MyProject.Queue do
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Plugin}

  @impl true
  def check do
    [
      Check.new!(:required, "queue.waiting", max: 10),
      Check.new!(:required, "queue.retries", max: 0)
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

</details>

<a id="current-command-reference"></a>

## Reference

| Task | Purpose |
| --- | --- |
| `mix plumbline` | Assess the project. Exit 0 for a pass or 1 for a failure. |
| `mix plumbline.climb` | Show the next gaps and how to verify a fix. |
| `mix plumbline.ratchet` | Compare the standard and API contracts with a base commit. |
| `mix plumbline.mutate` | Check whether tests catch a change. |
| `mix plumbline.llm` | Preview or run reviews, consumer trials and spec climbs. |

[Getting started](guides/getting-started.md) · [Elixir API](guides/overview.md) · [Contracts](guides/contracts.md) · [CI](guides/ci-and-locks.md) · [Changelog](CHANGELOG.md)

## Components

| Component                                    | Owner          | Responsibility                                             |
| -------------------------------------------- | -------------- | ---------------------------------------------------------- |
| [Core](guides/overview.md)                   | Mike Hostetler | Assess facts and order gaps.                               |
| [Project and CLI](guides/getting-started.md) | Mike Hostetler | Select checks, collect evidence and report results.        |
| [Contracts](guides/contracts.md)             | Mike Hostetler | Compare declarations with the public API and test results. |
| [GitHub](guides/github.md)                   | Mike Hostetler | Read repository settings.                                  |

## Credits and license

The mutation operators and parts of the runner are adapted from [Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543). See the [MIT notice](LICENSES/Covenant-MIT.txt) for attribution and terms.

[Contributor instructions](AGENTS.md) · [Contributor docs](docs/README.md) · [License](LICENSE)
