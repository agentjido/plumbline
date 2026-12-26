# Plumbline guides

Plumbline checks supplied facts against a standard. Its Mix commands can
also collect evidence and enforce a project's approved quality requirements.

## Assess supplied facts

Use `Plumbline.assess/2` when you already have the readings. You can run
this example in IEx with the library on the code path.

```elixir
alias Plumbline.{Assessment, Check, Standard}

standard =
  Standard.new!("service", [
    Check.new!("limit", "latency_ms", max: 500),
    Check.new!("goal", "latency_ms", max: 250, required: false)
  ])

assessment = Plumbline.assess(standard, %{"latency_ms" => 320})
true = Assessment.passed?(assessment)
false = Assessment.met?(assessment)
[%{id: "service.goal", gap: 70}] = Assessment.climb(assessment)
```

Both checks use the same reading. The requirement passes and the service
misses the target by 70 ms. A missing reading gives both checks the status
`:unknown` and blocks the requirement. Use `errors: %{"latency_ms" => :timeout}`
in the third argument to record a failed observation. The evaluator makes
no requests and performs no repairs.

## Assess a GitHub snapshot

Use the same API to assess saved facts. This example checks three
repository settings in memory.

```elixir
standard = Plumbline.Project.standard!("project", github: [repo: "owner/project"])
facts = %{
  "github.delete_branch_on_merge" => true,
  "github.allow_squash_merge" => false,
  "github.branch_protected" => true
}
assessment = Plumbline.assess(standard, facts)
false = Plumbline.Assessment.passed?(assessment)
[%{fact: "github.allow_squash_merge"}] = Plumbline.Assessment.climb(assessment)
```

For live reads, add the [GitHub plugin](github.md) to `.plumbline.exs`.
Run `mix plumbline --only github`. All GitHub operations are read-only.

## Migrate from the 0.9 project API

1. [Install Plumbline 1.0](getting-started.md#install) and save your 0.9
   configuration for comparison. Review each requirement before you
   replace the old settings.
2. Replace the old keyword settings in `.plumbline.exs` with an ordered list
   of checks. Include `:plumbline_default` for compile, format and test.
   Use `:jido` for the [full local standard](getting-started.md#use-the-jido-standard).
   A file replaces the application default.
3. Move API declarations and named behavior requirements into
   [ExUnit contracts](contracts.md). The new checks do not read standard,
   API or behavior locks. Delete `standard.lock` and run the
   [ratchet](ci-and-locks.md#ratchet-the-standard-against-the-base-branch)
   from the base branch instead.
4. Replace `mix plumbline.ci` with `mix plumbline`. Remove the base-lock
   extraction and `PLUMBLINE_BASE_LOCK`. Keep `mix deps.get --check-locked`.
   Inspect the [exit status](ci-and-locks.md) and the JSON schema before
   updating scripts that read the old report.
5. Run `mix plumbline --agent` and compare the selected checks, required
   thresholds and evidence with the 0.9 project. Run each
   [mutation target](getting-started.md#test-a-mutation) explicitly.

Compare coverage again after the upgrade. Plumbline excludes `test/support/`
from line coverage, so the percentage can increase or decrease. Doctor now
excludes `@moduledoc false` modules from documentation totals. Their specs
and struct types still count.

For example, replace a project that selected the baseline and strict
Credo with this list. Add the same required coverage floor that your
project previously enforced. This example uses 90%.

```elixir
[:plumbline_default, :credo, Plumbline.Plugins.Mix.Test.coverage(90)]
```

Use `mix plumbline --only CHECK` for focused checks. Use
`mix plumbline.climb --agent --limit 1` for the next action.
The [command migration table](tune.md) covers the retired tasks.

### Elixir callers

The root module now exports only
`assess/2` and `assess/3`. Use `Plumbline.Assessment.climb/2` to order gaps
from supplied facts.

| Removed call | Replacement |
| --- | --- |
| `Plumbline.checks/0,1` | Run `mix plumbline --agent` to inspect the resolved checks. Select plugins in `.plumbline.exs`. |
| `Plumbline.review/1,2` | Run `mix plumbline --agent` and read the failures. For injected commands, use `Plumbline.Project.assess(command: executor)`. The callback receives the executable, arguments and options. Return the output and exit code as a tuple. |
| `Plumbline.ci()` | Run `mix plumbline` and check its exit status. |
| `Plumbline.report()` | Run `mix plumbline --agent` for a fresh assessment. |
| `Plumbline.climb/0,1` | Run `mix plumbline.climb --limit 5`. |
| `Plumbline.Standard.for_project/1,2`, `name/1` and `assess/2` | Use `mix plumbline --agent` for current measurements. Use `Standard.new!/2` for supplied facts. |

Use `@behaviour Plumbline.Plugin` and define `check/0`. Add `command/0` for
one Mix command or `observe/2` for shared measurements.

## Check a Mix project

| Task | Guide |
| --- | --- |
| Install Plumbline and read the first report. | [Getting started](getting-started.md) |
| Check an endpoint or repository. | [Remote evidence](getting-started.md#read-remote-evidence) |
| Inspect the public interface. | [Public API contracts](getting-started.md#review-the-public-api) |
| Verify named requirements and scenarios. | [Shared test evidence](getting-started.md#share-test-evidence) |
| Find changes that the tests miss. | [Mutation testing](getting-started.md#test-a-mutation) |
| Enforce the local requirements on each change. | [CI](ci-and-locks.md) |

See the [command reference](https://github.com/agentjido/plumbline#current-command-reference)
for options and examples.
