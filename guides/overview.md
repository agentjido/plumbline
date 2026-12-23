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

Use the same API for Keeper's 46 GitHub checks. Supply one map of
normalized facts. A host can collect the facts over HTTP or load a saved
snapshot. This example supplies two readings and leaves 44 unknown.

```elixir
standard = Plumbline.GitHub.standard("jido")
facts = %{"actions.default_token" => "write", "actions.pr_approval" => true}
assessment = Plumbline.assess(standard, facts)
false = Plumbline.Assessment.passed?(assessment)
46 = length(assessment.results)
2 = Enum.count(assessment.results, &(&1.action == :plan))
```

If the host already reads a Keeper GitHub YAML file, pass the decoded
group map to `Plumbline.GitHub.standard("jido", config["groups"]["jido"])`.
Select groups by name. Include their prerequisites. The Plumbline group
accepts `measured.equals` and `coverage.min`. The host supplies the repository,
branch, job names and release conventions when it collects the facts.
Plumbline has no YAML dependency or built-in GitHub client.

An action of `:plan` identifies a possible correction. A trusted host must
select IDs, supply a repository profile and provide a reader to
`Plumbline.GitHub.Repair.plan!/4`. The two Actions findings above share
one operation. Review the subject and each old and new value. A separate
call to `Plumbline.GitHub.Repair.run/4` requires that plan, the same IDs in
`allow:` and explicit `get:` and `write:` functions. It checks the plan again
and reads each setting after a write. A conflict stops the batch. CI never
runs a repair.

## Migrate from the 0.9 project API

Use the Mix commands below for projects. The root module now exports only
`assess/2` and `assess/3`. Use `Plumbline.Assessment.climb/2` to order gaps
from supplied facts.

| Removed call | Replacement |
| --- | --- |
| `Plumbline.checks/0,1` | Run `mix plumbline --report` to inspect the resolved checks. Select plugins in `.plumbline.exs`. |
| `Plumbline.review/1,2` | Run `mix plumbline --agent` and read the failures. For a custom runner, use `Plumbline.Runner.run(plan, command)`. The callback receives the executable, arguments and options. Return the output and exit code as a tuple. |
| `Plumbline.ci()` | Run `mix plumbline.ci`. |
| `Plumbline.report()` | Run `mix plumbline --report --agent` for the saved result. |
| `Plumbline.climb/0,1` | Run `mix plumbline.climb --limit 5`. For a proposal, use `mix plumbline.lock` or `mix plumbline.lock --through readable`. |
| `Plumbline.Standard.for_project/1,2`, `name/1` and `assess/2` | Use `mix plumbline.tune` for project objectives and their evidence. Use `Standard.new!/2` for supplied facts. |

Record a fresh Tune baseline after migration. The provider digest changed.
Existing case IDs, findings and proof requirements still determine whether
a change preserves behavior. Run `mix plumbline.challenge` for current
mutation evidence. Climb no longer reads old Covenant matrices.

## Check a Mix project

| Task | Guide |
| --- | --- |
| Install Plumbline and read the first report. | [Getting started](getting-started.md) |
| Compare a change with a baseline. | [Measure changes with Tune](tune.md) |
| State a requirement and check its proof. | [Protect APIs and behavior](contracts.md) |
| Check which defects the tests miss. | [Challenge a proof](contracts.md#challenge-a-proof) |
| Review a lock and enforce it on the next change. | [Enforce a standard in CI](ci-and-locks.md) |

See the [command reference](https://github.com/agentjido/plumbline#current-command-reference)
for options and examples.
