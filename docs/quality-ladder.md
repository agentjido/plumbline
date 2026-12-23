# Choose checks for a project

The [project configuration](../.plumbline.exs) selects an ordered list
of requirements and goals. Earlier releases used a cumulative ladder.
See the [0.9 design](https://github.com/agentjido/plumbline/blob/84142ca/docs/quality-ladder.md)
for the original proposals.

## Local Jido standard

The [Jido standard](../guides/getting-started.md#use-the-jido-standard)
combines the local baseline with required checks and goals. Core uses the
requirement flag on each check. A group name has no effect on the verdict.
Coverage and Doctor each supply one observation for both thresholds.
Coverage excludes `test/support/` from totals and file rankings. Doctor checks
documentation on public modules and their public functions. It checks specs
and struct types in public and hidden modules and lists public findings first.
The [selection examples](../guides/getting-started.md#select-individual-checks)
show how to reuse individual checks without the full standard.

The local trials covered a consumer with all eight plugins and copies of
Jido Action, Signal and Character. All three packages passed tests and
Dialyzer. All three needed higher coverage, ExDoc groups and API contracts.
Keep these gaps visible when a project adopts the standard.

## What a developer should learn

1. Which guarantees does this package have, and what evidence supports them?
2. What important behavior still has no check?
3. Which change closes the first gap, and how can the developer verify it?

## Check the verdict

Run `mix plumbline` locally and in CI. Required checks determine the exit
status. `mix plumbline.climb` runs the same assessment and lists actionable
gaps without failing the job. See [Run Plumbline in CI](../guides/ci-and-locks.md).

## Choose a check

| Question | Evidence |
| --- | --- |
| Are all public modules documented and grouped? | [Doctor and package rules](../guides/getting-started.md#select-individual-checks) |
| Can a caller still use the reviewed interface? | [API contracts](../guides/contracts.md#protect-a-public-api) |
| Does the test suite cover each scenario? | [Structured ExUnit results](../guides/getting-started.md#share-test-evidence) |
| Do the tests detect a changed expression? | [Mutation results](../guides/getting-started.md#test-a-mutation) |
| Do the performance tests meet their budgets? | [Recorded timings](../guides/getting-started.md#measure-load-tests-and-benchmarks) |

## Built-in sources

The [source plugins](../guides/sources.md) ship with Plumbline. You choose
which facts to read. HTTP and GitHub run only on request. Combine these
readings with local evidence in a standard. Installing Plumbline adds no
network check to the default standard.

### Mutation evidence

The [mutation plugin](../guides/getting-started.md#test-a-mutation) reads
saved evidence for assessment and climb. Run the target explicitly. Each
suite must pass on the original. Each changed expression then gets a fresh
BEAM file. ExUnit and optional Lynx checks use that file in separate VMs.
The report checks the BEAM identity and the translated Lean module.

Review each surviving change in the suite that accepted it. A timeout,
an invalid mutation or incomplete evidence requires investigation. A proof
can fail because a tactic no longer applies. Show a specific wrong result
before claiming a behavioral defect.

### Earlier feature trial

In a second trial, an agent received two passing features and no hint
about which proof to edit. The climb identified the change from `>= 50`
to `> 50` in the delivery fee rule. The agent added checks at $49 and $50.
Detection rose from 5 to 10 of the same 10 changes. The other feature
stayed at 5 of 5. Only the delivery test changed.

StreamData and Benchee supply measurements through tests. The dependency
declaration alone gives no evidence of tested properties or performance.

## Additional evidence for higher assurance

Choose these checks when they address a concrete failure. A library can need release
checks at any standard. Keep investigation and experimental tools out of the default gate.

| Area | Trial | Evidence worth keeping |
| --- | --- | --- |
| Properties | Start with StreamData. Compare Hegel for reduction and replay. Evaluate PropCheck for stateful or concurrent behavior. | Property name, seed, case count, smallest failing input and replay command. Add the reduced case to regression tests. |
| Output fuzzing | Split ReqLLM streams across arbitrary boundaries, UTF-8 bytes and tool arguments. Repeat terminal events. Vary unknown fields, malformed JSON and truncated data. | Compare normalized buffered and streamed output. Check for one completion, preserved fields and a defined error or partial result. |
| Recovery | Generate Jido histories of start, signal, interruption, restart, restore and replay. Test state against a reference model. Consider external system fault testing separately. | Minimized sequence, observed state, expected state, seed and recovery trace. |
| Mutation | Run `mix plumbline.mutate NAME` on demand. | Review each changed expression and the result from each suite. |
| Performance | Use Benchee for a specific hot path with fixed inputs and controlled runtime versions. | Repeated measurements, variance and an agreed regression limit. |
| Verification | Compare Burnish in `:same` mode in a review job. Investigate Lynx and Lean for small state transitions, retries, scheduling, normalization or serialization. | State the property, assumptions and proof scope. Separate proof, property test and syntax check results. Never treat a proposed rewrite as approval to edit. |

## When to run a check

| When | Work |
| --- | --- |
| Local change | Give fast feedback on compilation, formatting, static review, affected tests and component boundaries. |
| Pull request | Run the active standard, bounded generated tests, contract tests, docs, dependency audit and package build on supported runtimes. |
| Scheduled run | Expand fuzzing, mutation, shuffled ordering, concurrency, recovery and performance campaigns. Retain reproducible failures. |
| Release | Inspect archive contents. Install the built archive in a clean consumer. Exercise the minimum runtime, public API, examples, migrations and upgrades. Run live integrations only with explicit authority. |

## Research trail

The Elixir QA thread
recorded five Jido trials covering discovery, enforcement, deliberate defects,
generated cases and verification. The historical run reported 787 advisory Credo
findings and 246 Reach smells alongside passing configured checks. This is why
the report must expose advisory results separately. These counts describe that run.

- [Reach](https://github.com/elixir-vibe/reach), [Covenant](https://github.com/tools4imps/covenant), [ExDNA](https://github.com/elixir-vibe/ex_dna)
- [StreamData](https://github.com/whatyouhide/stream_data), [Hegel](https://hex.pm/packages/hegel_elixir), [PropCheck](https://github.com/alfert/propcheck)
- [Burnish design and limits](https://github.com/QuinnWilton/burnish/blob/main/docs/how-it-works.md), [Lynx](https://github.com/josevalim/lynx)
