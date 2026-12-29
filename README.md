# Plumbline

[![Hex.pm 1.0.0-rc.3](https://img.shields.io/badge/hex-v1.0.0--rc.3-7952b3.svg)](https://hex.pm/packages/plumbline/1.0.0-rc.3)
[![HexDocs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/plumbline/1.0.0-rc.3/)
[![CI](https://github.com/agentjido/plumbline/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/agentjido/plumbline/actions/workflows/ci.yml)
[![License](https://img.shields.io/hexpm/l/plumbline.svg)](https://github.com/agentjido/plumbline/blob/main/LICENSE)
[![Ecosystem](https://img.shields.io/badge/ecosystem-jido.run-0ea5e9.svg)](https://jido.run/ecosystem)
[![Discord](https://img.shields.io/badge/discord-join-5865F2.svg?logo=discord&logoColor=white)](https://jido.run/discord)

Plumbline is an Elixir development tool for teams and coding agents who need
every change to a Mix project to meet a written quality standard. You list the
checks once, and `mix plumbline` runs them the same way locally and in CI.
When a requirement fails, `mix plumbline.climb` names the next fix and the
command that verifies it.

Plumbline is a standalone tool and does not require Jido. Its built-in `:jido`
standard applies the checks that Jido packages use.
[Documentation](https://hexdocs.pm/plumbline/1.0.0-rc.3/) · [Jido ecosystem](https://jido.run/ecosystem)

> **Status:** This README documents 1.0.0-rc.3, a release candidate. Commands,
> options and the JSON report can change before 1.0.0, so pin the exact version.
> The stable [0.9.0 release](https://hexdocs.pm/plumbline/0.9.0/) uses another
> configuration API; see the [migration guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/overview.html#migrate-from-the-0-9-project-api).

## Why Plumbline?

Quality rules usually live in CI scripts that pass or fail without saying which
rules are firm, which are goals, or what to fix first. A test suite can't notice
its own missing tests either: delete the only test for a requirement and every
remaining test passes. Plumbline keeps the rules in one reviewed list, keeps
each requirement apart from the tests that prove it, and turns each failure
into a step that a person or a coding agent can verify:

- **One command, locally and in CI.** `mix plumbline` exits 0 or 1 by the same rules everywhere. See the [Quick start](#quick-start).
- **Requirements and advisory goals.** The Jido standard requires 90% coverage and aims for 95%; only the requirement fails CI. See [Adopt the Jido standard](#adopt-the-jido-standard).
- **Reviewed public APIs.** A contract fails on an unreviewed export or spec. See [Catch an unreviewed API change](#catch-an-unreviewed-api-change).
- **Requirements that outlive their tests.** A declared requirement fails when no passing test covers it. See [Keep a requirement when its test is deleted](#keep-a-requirement-when-its-test-is-deleted).
- **Proof that tests catch a defect.** Mutation testing reports each changed expression that no test detects. See [Find changes your tests miss](#find-changes-your-tests-miss).
- **A next step for coding agents.** Climb gives each gap a prompt and a command that verifies the fix. See [Hand the next gap to a coding agent](#hand-the-next-gap-to-a-coding-agent).

## Requirements

- Elixir 1.18 or later 1.x, in a Mix project. You don't need Lean or Lake.
- Plumbline brings Credo, Dialyxir, Doctor and Req. The Jido standard's first
  Dialyzer run builds PLTs; it took about two minutes for the project below.
- Optional: a signed-in `gh` CLI for GitHub checks, and the Amp CLI or Claude
  Code for live model reviews.

## Installation

Add Plumbline to `deps/0` in `mix.exs`, pinned exactly because it's a release
candidate. It runs only from Mix tasks, so keep it out of your runtime:

```elixir
defp deps do
  [
    {:plumbline, "1.0.0-rc.3", only: [:dev, :test], runtime: false}
  ]
end
```

Run `mix deps.get`. If your project lists Credo, Doctor or Dialyxir with
`only: :dev`, change it to `only: [:dev, :test]`, or Mix stops with "Can't
continue due to errors on dependencies".

## Quick start

This checks a new Mix project against the default standard: compile with
warnings as errors, check formatting and run ExUnit. It runs locally and saves
its report under `_build`.

```sh
mix new cart
cd cart
```

Replace the `deps/0` function in `cart/mix.exs` with the one from
[Installation](#installation), then fetch it and run the checks:

```sh
mix deps.get
mix plumbline
```

```text
Plumbline · cart
  ✓ mix compile --warnings-as-errors
  ✓ mix format --check-formatted
  ✓ mix test --formatter Plumbline.Plugins.Mix.Test.Events --formatter ExUnit.CLIFormatter
PASS · 3/3 checks
```

The command exits 0. It also prints each check's start and duration on stderr;
add `--no-progress` to hide them. Now replace `lib/cart.ex` with code that
isn't formatted:

```elixir
defmodule Cart do
  @moduledoc "Prices a shopping cart."

  @doc "Returns the sum of the item prices."
  @spec total([integer()]) :: integer()
  def total(prices), do: Enum.sum( prices )
end
```

Replace `test/cart_test.exs` with a test for the new function:

```elixir
defmodule CartTest do
  use ExUnit.Case, async: true

  test "sums item prices" do
    assert Cart.total([3, 4]) == 7
  end
end
```

Run `mix plumbline` again. It prints the formatter's diff, ends with
`FAIL · 2/3 checks` and exits 1. Ask climb for the next step:

```sh
mix plumbline.climb --limit 1 --no-progress
```

```text
Plumbline · cart
project.format · Run mix format on the unformatted files and review the changes. Start at /path/to/cart/lib/cart.ex.
  Verify with mix plumbline --only format
```

The path is the absolute path on your machine. Run `mix format`, then
`mix plumbline` passes again with `PASS · 3/3 checks`.

## How it works

Plumbline reads a standard, collects facts with plugins, compares each fact
with its rule, and reports the result:

```text
.plumbline.exs        [:jido] or [:compile, :format, :test, ...]
  -> plugins          run commands and reads: mix test --cover, mix credo, gh api, HTTP GET
  -> facts            measured values, such as coverage = 92.4 or format = 0
  -> assessment       each check compares one fact with one rule
  -> status           met, drift, unknown or skipped
  -> mix plumbline    prints the result, saves the report, exits 0 or 1
  -> mix plumbline.climb   orders the gaps, with a next step and a verify command
```

- **Standard**: an ordered list of checks in `.plumbline.exs`. Named standards
  such as `:plumbline_default` and `:jido` expand to checks.
- **Check**: one rule on one fact, such as `coverage` at least 90. A check is
  either required or a goal, and it can require an earlier check to pass first.
- **Plugin**: a module that declares checks and supplies their facts by running
  one command or one read. Each plugin runs once per set of options.
- **Assessment**: the pure comparison in `Plumbline.assess/3`. It makes no
  requests and changes no files.
- **Gap**: an unmet check, with the measured value, the target, a next step and
  the arguments of a command that verifies a fix.

Each check ends in one of four states:

| Status | Meaning |
| --- | --- |
| `met` | The fact satisfies the rule. |
| `drift` | The fact falls outside the rule. |
| `unknown` | The evidence is missing or invalid, or a prerequisite failed. |
| `skipped` | The check doesn't apply on this platform. |

`mix plumbline` exits 1 when a required check has unknown evidence, or drift
that no active exception excuses. Unmet goals never fail the run. You own the standard, the tests and contracts
it reads, and every fix. Plumbline runs the checks and reports; it never edits
your code.

### Inspect the gaps

`mix plumbline.climb` lists requirements before goals and keeps declaration
order within each group. It reports a blocked check's prerequisite first. Each
gap has a short `next_step`, a full `prompt` for a coding agent and a `verify`
argument list. A completed climb exits 0 even when the assessment fails, so CI
uses `mix plumbline`.

A full `mix plumbline` run saves its report in `plumbline/assessment.json`
under `Mix.Project.manifest_path()`. Climb reuses that report while the
project's inputs and standard match, and runs the checks again when it's
missing or stale. Use `--fresh` after you change a tool or the environment.
`--only CHECK` runs one check and its prerequisites with fresh evidence and
leaves the full report unchanged, so finish a repair with a full `mix plumbline`.

## Built-in checks and standards

Plumbline 1.0.0-rc.3 ships these checks. Select them by name in
`.plumbline.exs`. The [check registry](https://github.com/agentjido/plumbline/blob/v1.0.0-rc.3/lib/plumbline/config.ex)
is the maintained list, and the
[getting started guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#select-individual-checks)
documents each one's options.

| Group | Checks | What runs |
| --- | --- | --- |
| Default, `:plumbline_default` | `:compile`, `:format`, `:test` | Local Mix commands |
| Added by `:jido` as requirements | `:unused_deps`, `:xref`, `:credo`, `:dialyzer`, line coverage, `:public_api`, `:behavior`, `:doctor`, `:package_rules`, `:inventory` (usage rules) | Local Mix commands and file reads |
| Added by `:jido` as goals | `:reach`, `:ex_dna`, `:plumbline_credo`, a component inventory, load tests and benchmarks | Local; `:reach` and `:ex_dna` need those packages in your project |
| Opt-in, local | `:dependencies`, `:test_suite`, `:examples`, `:performance` | Local file reads and the shared ExUnit run |
| Opt-in, remote | `:http`, `:github` | Read-only network requests |
| Saved evidence | `:mutation`, `:llm` | Read results saved by `mix plumbline.mutate` and `mix plumbline.llm` |

The Jido standard sets these measured thresholds. Requirements fail CI; goals
only appear in climb:

| Measurement | Required | Goal |
| --- | ---: | ---: |
| Line coverage outside `test/support/` | 90% | 95% |
| Public function documentation in public modules | 90% | 100% |
| Function typespecs in public and hidden modules | 90% | 100% |
| Module documentation, struct types and exception documentation | 100% | |

`:jido` also requires a clean compile and format, passing tests, no unused
dependencies, no compile-connected cycles, strict Credo, Dialyzer with no
unused filters, ExDoc module groups and guides, a `usage-rules.md` file, public
API contracts without drift and a passing test for each declared requirement,
Gherkin scenario and numbered lesson. If `.reach.exs` exists, `mix reach.check
--arch` must also pass. `:jido` never starts a mutation run or a remote read.

## Examples

Each example continues in the `cart` project from the
[Quick start](#quick-start) and ran against 1.0.0-rc.3. Each one sets
`.plumbline.exs` in the project root, replacing the previous version. None
needs credentials unless it says so.

### Adopt the Jido standard

Use the Jido standard when you publish a package and want documentation, types
and API contracts held to a floor. The first run builds Dialyzer's PLTs under
`_build` and your Mix home. Create `.plumbline.exs`:

```elixir
[:jido]
```

```sh
mix plumbline.climb --limit 3 --no-progress
```

```text
Plumbline · cart
project.public_api.missing · Add a public_api contract for Cart.
  Verify with mix plumbline --only public_api.missing
project.package_rules.module_groups · Add Cart to groups_for_modules in mix.exs.
  Verify with mix plumbline --only package_rules.module_groups
project.inventory.usage_rules · Add a title to usage-rules.md.
  Verify with mix plumbline --only inventory.usage_rules
```

Close the three gaps. Add an API contract in `test/cart_api_test.exs`:

```elixir
defmodule CartAPITest do
  use Plumbline.APICase, async: true

  public_api Cart do
    @spec total([integer()]) :: integer()
    @deny debug: :all
  end
end
```

Add these two keys to the keyword list in `project/0` in `mix.exs`:

```elixir
docs: [groups_for_modules: ["Public API": [Cart]]],
package: [files: ~w(lib mix.exs README.md usage-rules.md)],
```

Create `usage-rules.md`:

```markdown
# Cart usage rules

## Totals

Call `Cart.total/1` with a list of integer prices.
```

`mix plumbline` now ends with `PASS · 25/31 checks` and exits 0. The six
misses are goals, such as Reach boundaries and load tests, and climb lists
them after any requirement. The
[Jido standard guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#use-the-jido-standard)
covers each check.

### Catch an unreviewed API change

The contract above lists what callers may use from `Cart`. Add a function to
`Cart` in `lib/cart.ex`, after `total/1`, without updating the contract:

```elixir
@doc "Applies a percentage discount."
@spec discount(integer(), integer()) :: integer()
def discount(total, percent), do: total - div(total * percent, 100)
```

```sh
mix plumbline --only public_api --no-progress
```

```text
Plumbline · cart
  ✓ mix compile --warnings-as-errors
  ✗ public_api.changed (1)
Cart + @spec discount(integer(), integer()) :: integer()
  ✓ public_api.missing
FAIL · 2/3 checks
```

The command exits 1, and `mix test` fails the contract test with the same
line. After review, add `@spec discount(integer(), integer()) :: integer()` to
the `public_api Cart` block and the check passes. Removing or changing an
existing export fails the same way. The
[contracts guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/contracts.html#protect-a-public-api)
covers hidden modules, callbacks and denied exports.

### Keep a requirement when its test is deleted

A behavior contract names a requirement in `.plumbline.exs` or a Gherkin file,
apart from the tests. If no passing test covers it, the check fails. Declare a
requirement in `.plumbline.exs`:

```elixir
[:jido, {:behavior, requirements: ["empty cart"]}]
```

`mix plumbline --only behavior --no-progress` reports
`✗ behavior.requirement_empty_cart (false)` and exits 1, because no test claims
it yet. Add a scenario in `features/cart.feature`:

```gherkin
Feature: Cart
  Scenario: adds an item
    Given an empty cart
    When I add an item that costs 4
    Then the total is 4
```

Replace `test/cart_test.exs` with tests that name the requirement and the
scenario by their exact titles:

```elixir
defmodule CartTest do
  use Plumbline.BehaviorCase, async: true

  requirement "empty cart" do
    assert Cart.total([]) == 0
  end

  scenario "Cart", "adds an item" do
    assert Cart.total([4]) == 4
  end

  test "sums item prices" do
    assert Cart.total([3, 4]) == 7
  end
end
```

```sh
mix plumbline --only behavior --no-progress
```

```text
Plumbline · cart
  ✓ mix test --formatter Plumbline.Plugins.Mix.Test.Events --formatter ExUnit.CLIFormatter
  ✓ behavior.unverified
  ✓ behavior.requirement_empty_cart
  ✓ behavior.scenario_cart_adds_an_item
PASS · 4/4 checks
```

Delete the `scenario` test and the run fails again with
`✗ behavior.scenario_cart_adds_an_item (false)`. Plumbline reads the feature
file's titles but doesn't execute its steps; your ExUnit assertions do. The
[shared test evidence guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#share-test-evidence)
covers tags, per-file minimums and numbered lessons.

### Find changes your tests miss

Mutation testing changes one expression at a time, runs the tests in a
temporary copy of the project, and reports each change no test detected. It
runs your tests with your permissions and writes its results under `_build`.
Add `lib/shipping.ex` and `test/shipping_test.exs`:

```elixir
defmodule Shipping do
  @moduledoc "Shipping charges."

  @doc "Returns the shipping charge in cents for an order total in cents."
  @spec charge(integer()) :: integer()
  def charge(total) when total >= 5000, do: 0
  def charge(_total), do: 500
end
```

```elixir
defmodule ShippingTest do
  use ExUnit.Case, async: true

  test "orders over 50.00 ship free" do
    assert Shipping.charge(6000) == 0
  end

  test "small orders pay 5.00" do
    assert Shipping.charge(1000) == 500
  end
end
```

Define the target in `test/plumbline/mutations/shipping.exs`, and add
`test_ignore_filters: [~r"^test/plumbline/"]` to `project/0` in `mix.exs` so
`mix test` doesn't warn about Plumbline's files under `test/`:

```elixir
[
  source: "lib/shipping.ex",
  exunit: "test/shipping_test.exs",
  sites: :auto
]
```

```sh
mix plumbline.mutate shipping
```

The run tries 11 changes, detects 8 and exits 1. The three survivors sit on
the free-shipping boundary:

```text
exunit · %{"detected" => 8, "survived" => 3}
lib/shipping.ex:6:32 comparison_swap >= -> > survived exunit. Review test/shipping_test.exs. ExUnit called the function. Check the changed branch.
lib/shipping.ex:6:35 integer_shift 5000 -> 5001 survived exunit. Review test/shipping_test.exs. ExUnit called the function. Check the changed branch.
lib/shipping.ex:6:35 integer_shift 5000 -> 4999 survived exunit. Review test/shipping_test.exs. ExUnit called the function. Check the changed branch.
```

Add a boundary test to `ShippingTest`, and the next run reports
`exunit · %{"detected" => 11}` and exits 0:

```elixir
test "free shipping starts at exactly 50.00" do
  assert Shipping.charge(5000) == 0
  assert Shipping.charge(4999) == 500
end
```

To require this evidence in CI, set `.plumbline.exs` to
`[:plumbline_default, {:mutation, targets: ["shipping"]}]`. Assessment reads
the saved result and never starts a mutation run. After a change to the code,
tests or `mix.exs`, the check reports `Stale mutation evidence. Run mix
plumbline.mutate shipping.` until you run it again. The
[mutation guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#test-a-mutation)
covers operators, reviews of survivors and Lynx proofs.

### Hand the next gap to a coding agent

Climb's JSON gives an agent one gap, an instruction and a verification command.
Set `.plumbline.exs` back to `[:jido]` and read the first gap. This uses `jq`
to shorten the output:

```sh
mix plumbline.climb --compact --limit 1 --no-progress | jq '{passed, gap: .gaps[0] | {id, next_step, verify}}'
```

```json
{
  "passed": false,
  "gap": {
    "id": "project.coverage",
    "next_step": "Raise line coverage from 75.0% to at least 90%. Cover 1 more line. Start at lib/cart.ex lines 10.",
    "verify": [
      "mix",
      "plumbline",
      "--only",
      "coverage"
    ]
  }
}
```

`Cart.discount/2` has no test yet. Each gap's `prompt` field holds the full
instruction for an agent, and climb only reports; the agent makes the change.
Give your agent the Plumbline skill from
`deps/plumbline/skills/plumbline/SKILL.md`, or this instruction:

```text
Run `mix plumbline.climb --compact --limit 1`. If `passed` is true,
report any remaining goal and stop. Otherwise, read the first gap
and use its `prompt` to fix the cause. Preserve the standard and
existing assertions. Run the command in `verify`, then run
`mix plumbline`. Report what changed and what still fails.
```

After a test for `discount/2`, climb moves on to
`Add a public_api contract for Shipping.` The
[repair guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#verify-a-repair)
describes the JSON fields.

### Add a project plugin

A plugin adds a check that's specific to your project. For one Mix command,
implement `check/0` and `command/0`. This one requires a clean ExDoc build, so
first add `{:ex_doc, "~> 0.40", only: :dev, runtime: false}` to `deps/0` and
run `mix deps.get`. Define the plugin in `.plumbline.exs` and select it in the
list at the end of the file:

```elixir
defmodule MyProject.Docs do
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command}

  @impl true
  def check, do: Check.new!(:required, "docs", equals: 0)

  @impl true
  def command, do: Command.mix(~w(docs --warnings-as-errors))
end

[:plumbline_default, MyProject.Docs]
```

Keep the plugin out of `lib/`. Plumbline is a development dependency, so a
production build warns about the Plumbline modules the plugin uses, and your
package would ship the plugin. A test that calls the plugin loads it with
`Plumbline.Config.load!()`.

`mix plumbline` adds `✓ mix docs --warnings-as-errors` and ends with
`PASS · 4/4 checks`. A docs warning makes the command exit nonzero, which
fails the `docs` requirement. See
[Plumbline.Plugin](https://hexdocs.pm/plumbline/1.0.0-rc.3/Plumbline.Plugin.html)
for the callbacks.

### Measure several facts from one read

An observer plugin reads once and supplies several facts. This one checks two
queue limits from one reading. Put it in `.plumbline.exs` and replace the
sample reader with your own function:

```elixir
defmodule MyProject.Queue do
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Plugin}

  @impl true
  def check, do: [limit("queue.waiting", 10), limit("queue.retries", 0)]
  defp limit(fact, max), do: Check.new!(:required, fact, max: max)

  @impl true
  def options!(opts), do: Keyword.validate!(opts, [:read])

  @impl true
  def observe(keys, opts) do
    case opts[:read].() do
      {:ok, %{waiting: n, retries: r}}
      when is_integer(n) and n >= 0 and is_integer(r) and r >= 0 ->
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

[:plumbline_default, {MyProject.Queue, read: fn -> {:ok, %{waiting: 12, retries: 0}} end}]
```

With 12 jobs waiting and no retries, `mix plumbline` reports
`✗ queue.waiting (12)`, ends with `FAIL · 4/5 checks` and exits 1. Climb
prints `project.queue.waiting · Check whether the workers are running.` If the
reader returns anything else, both facts become `unknown` and climb asks you
to restore the metrics. Use `Check.new!(:goal, "queue.waiting", max: 10)` to make a limit advisory.

Plumbline passes the requested fact names and the validated options to
`observe/2`, and `Plugin.result/2` limits the result to those names. In
`recommend/1`, match `status: :unknown` first, then match rows by `fact`,
because `id` includes the standard name. Return a string, or a next step and
verification arguments. Implement `prompt/1` to write the agent's instruction
yourself. The [plugin guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/sources.html)
covers built-in observers.

### Check a live endpoint and GitHub settings

Remote checks are opt-in and read-only. This standard sends one GET request to
hex.pm and three read-only `gh api` requests to GitHub. The GitHub check needs
the `gh` CLI signed in. Set `.plumbline.exs`:

```elixir
[
  :plumbline_default,
  {:http,
   name: :hex,
   url: "https://hex.pm/api/packages/plumbline",
   status: 200,
   latency_ms: 2000,
   json: [{"name", "plumbline"}]},
  {:github, repo: "agentjido/plumbline"}
]
```

```sh
mix plumbline --no-progress
```

```text
Plumbline · cart
  ✓ mix compile --warnings-as-errors
  ✓ mix format --check-formatted
  ✓ mix test --formatter Plumbline.Plugins.Mix.Test.Events --formatter ExUnit.CLIFormatter
  ✓ http.hex.status
  ✓ http.hex.latency_ms
  ✓ http.hex.body.name
  ✓ github.delete_branch_on_merge
  ✓ github.allow_squash_merge
  ✓ github.branch_protected
PASS · 9/9 checks
```

Use `--only http` or `--only github` to run one of them. A failed connection
supplies no facts, so the checks become `unknown`. The
[remote evidence guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#read-remote-evidence)
lists the HTTP limits, and the
[GitHub guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/github.html) lists
the other setting groups.

### Assess facts you already have

`Plumbline.assess/3` evaluates readings you supply, with no Mix project run,
no requests and no file writes. Save this as `assess.exs` and run
`mix run assess.exs`:

```elixir
alias Plumbline.{Assessment, Check, Standard}

standard =
  Standard.new!("service", [
    Check.new!("limit", "latency_ms", max: 500),
    Check.new!("goal", "latency_ms", max: 250, required: false)
  ])

assessment = Plumbline.assess(standard, %{"latency_ms" => 320})
IO.inspect(Assessment.passed?(assessment))
#=> true
IO.inspect(Assessment.climb(assessment) |> Enum.map(&Map.take(&1, [:id, :status, :gap])))
#=> [%{id: "service.goal", status: :drift, gap: 70}]

failed = Plumbline.assess(standard, %{}, errors: %{"latency_ms" => :timeout})
IO.inspect(Assessment.passed?(failed))
#=> false
```

The 320 ms reading meets the 500 ms requirement and misses the 250 ms goal by
70 ms, so the assessment passes. A failed read makes both checks `unknown`,
which fails the requirement. The
[Elixir API guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/overview.html#assess-supplied-facts)
assesses a saved GitHub snapshot the same way.

### Ask a model to review the package

`mix plumbline.llm` prepares review questions, such as whether the docs agree
with the code, and checks a model's answers against the cited source lines.
Previewing a question runs offline and calls no model:

```sh
mix plumbline.llm --list
mix plumbline.llm jido_docs
```

The preview prints the question, the answer format and each source file with
line numbers, here `README.md`, `usage-rules.md` and `lib/cart.ex`.

The next command is **unverified for this README**: it needs a paid Amp
account. It runs three model sessions through the installed Amp CLI, sends the
listed source files to the model, and bills your Amp account. Choose a new
private directory for the replies:

```sh
mix plumbline.llm --all --live tmp/reviews-1 --provider amp
mix plumbline.climb --with-llm --only llm --compact
```

Without saved replies, the second command reports all 11 review goals as
`unknown`, and `passed` stays `true` because reviews are advisory. With
replies, climb lists each cited finding for you to confirm or dismiss. Keep
live reviews out of CI. The
[review guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#review-a-question)
covers replay, decisions and consumer trials.

## Configure the standard

`.plumbline.exs` is Elixir code that Plumbline evaluates, so review changes to
it like any other code. It must return a nonempty list of checks, which
replaces the default. Commit it so CI and every developer run the same
standard.

### Override defaults

Without `.plumbline.exs`, Plumbline uses the application default, which is
`:plumbline_default` (`[:compile, :format, :test]`). To make the Jido standard
the default for a project without the file, add this to `config/config.exs`:

```elixir
config :plumbline, default: :jido
```

Raise the Jido thresholds with options from 90 to 100, and add checks after
it. This list requires 95% coverage, full docs and specs, and saved mutation
evidence:

```elixir
[{:jido, coverage: 95, docs: 100, specs: 100}, :mutation]
```

`[jido: [coverage: 95]]` is the same declaration in keyword form.

### Combine checks

Select individual checks with `:only`, group them under local names, or put a
reusable standard in a module whose `checks/1` returns a list:

```elixir
[
  :plumbline_default,
  {:doctor, only: [:specs]},
  {:package_rules, only: [:guides]},
  {:inventory, only: [:usage_rules]}
]
```

`[build: [:compile, :format], suite: [:test]]` reports checks as
`build.compile` and `suite.test`. List each prerequisite before the check that
needs it. Plumbline rejects a missing or misplaced prerequisite before it runs
a command, and a check whose prerequisite fails stays `unknown` while
independent checks continue. See
[prerequisites](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#declare-prerequisites)
and [reusable standards](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#select-individual-checks).

### Current command reference

| Task | Command |
| --- | --- |
| Run the full standard locally or in CI | `mix plumbline` |
| Get the assessment as JSON | `mix plumbline --agent` |
| Verify one check and its prerequisites | `mix plumbline --only credo` |
| Split CI into a test job and a job for the rest | `mix plumbline --from test`, `mix plumbline --except test` |
| List the gaps, requirements first | `mix plumbline.climb` |
| Get one gap and the summary as JSON | `mix plumbline.climb --compact --limit 1` |
| Get one gap and all measurements as JSON | `mix plumbline.climb --agent --limit 1` |
| Repeat the assessment before listing gaps | `mix plumbline.climb --fresh` |
| Preview the mutation sites of a target | `mix plumbline.mutate shipping --list` |
| Run a mutation target | `mix plumbline.mutate shipping` |
| List the review questions | `mix plumbline.llm --list` |
| Preview a review question offline | `mix plumbline.llm jido_docs` |
| Run the three grouped reviews with Amp (paid) | `mix plumbline.llm --all --live NEW_DIR --provider amp` |
| Check saved replies offline | `mix plumbline.llm --all --replay DIR` |
| Include saved reviews in one climb | `mix plumbline.climb --with-llm` |

`mix plumbline` exits 0 when every requirement passes and 1 when a required
check has drift or missing evidence. Each command takes `--help` for all its
options. The [CI guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/ci-and-locks.html)
shows the CI steps, and the getting started guide covers
[recording review decisions](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#review-individual-findings),
[consumer trials](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#test-a-consumer-task)
and [mutation options](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html#find-and-run-changes).

## When to use something else

- Use a CI script or a Mix alias when you only need to run a fixed set of tools
  and read pass or fail. Use Plumbline when you need thresholds, advisory goals,
  API and behavior contracts, or a ranked next step.
- Stay on Plumbline 0.9.0 if your CI depends on `mix plumbline.ci` and its lock
  files and you can't migrate yet. The
  [command migration table](https://hexdocs.pm/plumbline/1.0.0-rc.3/tune.html)
  maps each 0.9 command to its replacement.

## Documentation

- [Getting started](https://hexdocs.pm/plumbline/1.0.0-rc.3/getting-started.html):
  install, read the first report and choose checks.
- [Protect APIs and behavior](https://hexdocs.pm/plumbline/1.0.0-rc.3/contracts.html):
  write API and behavior contracts.
- [Run Plumbline in CI](https://hexdocs.pm/plumbline/1.0.0-rc.3/ci-and-locks.html):
  exit status and JSON reports.
- [Collect facts with plugins](https://hexdocs.pm/plumbline/1.0.0-rc.3/sources.html):
  remote reads and your own facts.
- [Check a GitHub repository](https://hexdocs.pm/plumbline/1.0.0-rc.3/github.html):
  the read-only repository checks.
- [Elixir API and 0.9 migration](https://hexdocs.pm/plumbline/1.0.0-rc.3/overview.html):
  `Plumbline.assess/3` and the upgrade from 0.9.
- [mix plumbline](https://hexdocs.pm/plumbline/1.0.0-rc.3/Mix.Tasks.Plumbline.html)
  and [Plumbline.Plugin](https://hexdocs.pm/plumbline/1.0.0-rc.3/Plumbline.Plugin.html):
  the command and the plugin API reference.
- [Curated Credo rules](https://github.com/agentjido/plumbline/blob/v1.0.0-rc.3/docs/credo.md):
  the rules behind `:plumbline_credo`.

## Versions and support

- Current release: 1.0.0-rc.3, installed with
  `{:plumbline, "1.0.0-rc.3", only: [:dev, :test], runtime: false}`. Plumbline
  follows Semantic Versioning; release candidates can still change before 1.0.0.
- Supported: Elixir 1.18 and later 1.x (`~> 1.18`) on OTP 27 to 29. CI tests a
  consumer project on Elixir 1.18 with OTP 27 and 28, 1.19 with OTP 28, and 1.20
  with OTP 29.
- Maintenance: new features and fixes, including security fixes, ship as the
  next 1.0 release candidate. The 0.9 line receives no further releases;
  upgrade with the [migration guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/overview.html#migrate-from-the-0-9-project-api).
  The [security policy](https://github.com/agentjido/plumbline/blob/main/SECURITY.md)
  states the same policy.
- Report a security issue through
  [GitHub private vulnerability reporting](https://github.com/agentjido/plumbline/security/advisories/new),
  not a public issue. The security policy says what to include and what to expect.
  Release notes are in the [changelog](https://hexdocs.pm/plumbline/1.0.0-rc.3/changelog.html).

## Community and contributing

- [Join the Jido Discord](https://jido.run/discord)
- [Report an issue](https://github.com/agentjido/plumbline/issues)
- [Contributor instructions](https://github.com/agentjido/plumbline/blob/main/AGENTS.md)
  and [contributor docs](https://github.com/agentjido/plumbline/blob/main/docs/README.md)

## License

[Apache-2.0](https://github.com/agentjido/plumbline/blob/main/LICENSE). The
mutation operators and parts of the runner are adapted from
[Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543)
under the [MIT license](https://github.com/agentjido/plumbline/blob/main/LICENSES/Covenant-MIT.txt).
