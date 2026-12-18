# Climbing the quality ladder

Use this note when adding a Plumbline layer. It preserves the design ideas from
Elixir QA and relates
them to the [Jido package quality standards](https://jido.run/docs/contributors/package-quality-standards).
The [README](../README.md) describes what a developer can run today.

## What a developer should learn

1. Which guarantees does this package have, and what evidence supports them?
2. What important behavior still has no check?
3. Which change closes the first gap, and how can the developer verify it?

Plumbline owns the versioned standard, the order of improvements, and the comparison
with accepted results. Each plugin supplies a check. The Elixir skill can help an agent
choose and implement a remedy. A developer can use the package without the skill.

## Measure the project standard

[`Plumbline.Standard`](../lib/plumbline/standard.ex) derives ordered objectives
from the resolved CI plan. Each objective has one target and unit. A full
run measures the entire plan. `--through readable` retains the independent
checks and suite. `--only credo` limits the measurement to the host Credo
command. Only the full report can claim completion.

Run `mix plumbline.tune --agent` in the consumer. Check that an unchanged
run repeats the measurements. Remove the assertion that detects the defect in a
disposable copy and rerun the visible challenge. The proof must still pass
on clean code. Detection must fall from one to zero. A missing or stale
challenge must give an unverified result. See the [challenge procedure](../README.md#defect-detection).

Tune uses the CI policy and leaves the saved CI measurements intact. Only a maintainer can approve a change to intended behavior.

## Ordered CI standards

[Plumbline.Standards](../lib/plumbline/standards.ex) defines the sequence.
The position of an entry determines the order of work. Its name identifies
it in a lock. Appending a new standard leaves existing requirements in place.
Inserting one before a protected standard adds a requirement on upgrade.
Review that change when you change the package version.

Plumbline is the first consumer. Install it in an empty Mix project as a second check.
Use a separate consumer package for the next trial.

| Standard | Evidence | What to try next |
| --- | --- | --- |
| Build | Formatting, compilation without warnings, no compile-connected cycles, no unused lock entries where applicable | Exercise supported Elixir and OTP pairs. |
| Readable | Strict project Credo and the selected extra rules, including the default [`plumbline_credo` pack](credo.md#local-rules) | Use ExSlop to catch common generated-code mistakes. Try ExDNA with a baseline of existing clones. Reject new clone pairs by identity. |
| Tested | The coverage suite passes and Mix line coverage reaches at least 90% | Keep property checks and replay cases beside examples. Use `mix plumbline --only coverage --agent` for missed lines. Reserve ExCoveralls for optional exports. |
| Documented | Doctor checks module docs, public function docs, specs and struct types | Build docs with warnings as errors. Compile examples and check links. |
| Type checked | Dialyzer passes | Track new and stale suppressions separately. A moved source line alone should not create a new warning. |

## How plugins affect a standard

[Standards](../lib/plumbline/standards.ex) owns check IDs, order, requirements
and default repairs. The [catalog](../lib/plumbline/catalog.ex) binds providers
and activation conditions to those keys. The default selection ships with
the package version. A consumer can [add a project check](../README.md#add-a-project-plugin)
without repeating the defaults.

Use [`Plumbline.Plugin`](../lib/plumbline/plugin.ex) for every provider. The
resolver selects `plan/2` when present. It also accepts the original `check/0`
and `check/1` forms. The engine binds each command to its planned ID and
records its exit code, metrics and findings. The optional `decode/2` callback
can supply a specific repair. A plugin cannot assign itself to a standard.

- **Build** uses the configured Xref cycle limit. A limit above zero leaves
  a gap, even when the command exits successfully. A label change has no effect.
- **Readable** requires strict project Credo. The [local pack](credo.md#local-rules)
  and installed packs share one `plumbline_credo` run. A failed enabled pass loses
  Readable. Disabling the Plumbline step alone does not invalidate Readable.
  A version 2 lock protects the enabled rule selection.
- **Tested** uses the largest of 90%, the configured threshold and the
  protected floor. Only the total from this run counts.
- **Documented** uses the selected Doctor policy. Module actions, package
  rules and inventory findings keep their own sources.
- **Standalone checks** keep their module IDs even when two commands have
  identical arguments. These checks and the API contracts remain required.

Version 3 [evidence](../README.md#evidence-and-stale-results) stores the
observations before lock classification. The report, repair list and lock
preview use this evidence without running checks. A lock-only change can
reclassify the observations.
A changed declared input requires new evidence before a proposal.

## Decide what to protect

The preview shows four facts before it lists repairs.

1. **Protected** shows the standard, coverage floor and contract protection
   in `test/plumbline/standard.lock`. A regression fails CI.
2. **Measured** shows the last standard met in sequence. CI runs every
   enabled check. Higher checks are advisory when a lock exists.
3. **CI** shows whether the saved run passed the required checks. It lists
   failed checks even when the measured standard meets the lock.
4. **Available** shows what `mix plumbline.lock` can propose.
   Use `--through NAME` to select a smaller step.

`mix plumbline.climb` lists up to five distinct repairs. The proposal
does not use a repair slot. Use `--limit N` to select a different batch.
Fix required checks before working on higher standards. For each Credo
check, the list groups findings by file. Start with the rule and line
shown for that file. Run `mix plumbline.ci` to refresh the list.

A lower coverage percentage can be advisory. An ExUnit failure during
coverage fails CI at every protected level. Plumbline discards the
incomplete percentage. Run `mix test --seed 0` to investigate the tests.

Without a lock, every enabled check is required. A package can propose the
standard it reached even when a later check fails. API tests, behavioral
obligations and other enabled independent checks remain required after adoption.

Run `mix plumbline.lock` to inspect the proposed file. Add `--write` to
update `test/plumbline/standard.lock` for Git review. Local checks use the
file immediately. A higher measurement alone leaves it unchanged. For
approved protection in CI, set `PLUMBLINE_BASE_LOCK` to an independent copy
from the approved revision. See [Protect an improvement](../README.md#protect-an-improvement).

## A local climb

This trial used a temporary Mix package with two functions, one API contract
and all baseline checks enabled. The table uses the current standard names.
Each row shows a fresh `mix plumbline.ci` run.
Read the result and first action with `mix plumbline --report`. Run
`mix plumbline.climb` for up to five distinct actions. Pass `--limit N`
to request a smaller or larger batch. Rerun CI to measure the next round.

| Protected | Measured | CI exit | Observation |
| --- | --- | --- | --- |
| None | Build | 1 | Credo flagged `IO.inspect/1`. Coverage was 50%. Doctor found two missing function docs. |
| Build + API | Build | 0 | Same code. All three findings became advisory. |
| Build + API | Readable | 0 | Removing the debug call made Readable ready for review. |
| Readable + API | Build | 1 | Restoring the debug call broke the accepted standard. |
| Readable + API | Tested | 0 | Removing the call and testing both functions raised coverage to 100%. |
| Tested + API | Readable | 1 | Removing the second assertion dropped coverage to 50%. |
| Tested + API | Type checked | 0 | Restoring the test and adding both docs met Documented. Dialyzer already passed. |
| Documented + API | Tested | 1 | Removing the docs now blocked CI. |
| Type checked + API | Documented | 1 | An incorrect private function spec failed Dialyzer. The public API still passed. |
| Type checked + API | Type checked | 0 | The clean package met every accepted requirement. |

Each proposal preserved the same API digest. The proposal for `tested` added
the measured coverage floor. A package that meets `type_checked` can use
`mix plumbline.lock --through documented` to preview a smaller step.

## Compare changes within a standard

The current lock protects cumulative standards, a coverage floor in whole percentage
points from Tested, API tests and approved behavior files. A package that fixes 70 of 72 Credo
findings still measures Build. Both remaining findings are advisory.

With `--against`, Tune reports new Credo finding IDs and changes to passing
cases separately from the totals. The comparison uses the selected report.
It has no effect on the approved lock.

For a future trial, let a maintainer accept the two outstanding findings
by rule, module and source expression. A moved line should still match.
Removing one finding and introducing another should fail that comparison.
Once the set is empty, propose Readable and retire the temporary list. Keep this
separate from the Readable standard of zero findings.

## Behavior protection at every standard

The [behavior contracts](../guides/contracts.md) define each required
observation. Tune and the independent `obligations` check use
the same declarations and ExUnit events. A passing case must have one
matching primary test. The checks respect the test helper's exclusions.
A runtime error leaves conformance unverified and blocks CI.

[Product boundaries](../guides/contracts.md#product-boundaries) apply at
every level. A negative requirement needs a named proof. An exclusion
records a scope decision. Its optional direct dependency check can block
CI, but the exclusion itself earns no proof credit. The climb shows the
reason for each boundary even when no repairs remain. A change to an
approved boundary needs maintainer review.

Use [Gherkin features](../guides/contracts.md#gherkin-features) to add
business scenarios at any level. Each `.feature` file under
`test/plumbline/behavior/` declares one obligation. Plumbline matches
the obligation and scenario IDs to the tags on one primary ExUnit test.
An agent can [add a separate test](../guides/contracts.md#strengthen-a-protected-case)
under `test/contracts/strength/` without changing an approved proof.
All tests for the case must pass. CI records a missing or failing case.
The climb lists
specific behavior repairs before general quality improvements.
In the isolated subscription example, two passing proofs left
`BR-001/prevent-new-claims` missing. The third proof cleared the repair
and made Build + Behavior available for review.

An agent can [follow the case through the climb](../guides/contracts.md#climb-a-scenario-as-an-agent)
with `mix plumbline.climb --agent --limit 1`. In the payment retry test,
ordinary tests passed before a proof existed. The climb identified the
missing case. A new assertion exposed a second credit on retry. After the
code change, the focused run passed. Full CI then cleared the failure with
the same requirement digest. Named cases in `standard.exs` support the
same process without a feature file.

In a separate offline maintainer simulation, the host blocked a write
after access was revoked. A check for successful writes alone passed
despite an attempt. The proof then checked attempts and successful
writes. After the code fix, that proof detected 6 of 10 changes from
`mix plumbline.challenge hozen.retry.I1 --module Maintainer`.
With `--control test/allowed_test.exs`, a separate test for an authorized
write detected the remaining four changes. The climb paused for review.
The revoked case kept its six detections.

Run `mix plumbline.behavior` for the named scenarios. Add `--feature proofs`
or `--scenario inconclusive` to check a smaller set. Plumbline uses
`test/contracts/features/proofs.feature` to describe its four existing
proof cases. The `@covers:plumbline.proofs.I1` reference must match the
case list in the standard exactly. The lock preview adds a separate
`contract` digest for this file. A focused run leaves the climb unchanged.
Use `mix plumbline.ci` to update the saved outcomes and `mix plumbline --report`
to see pass counts by obligation.

Plumbline records a separate `behavior` digest in a proposal only after
a successful check. The digest covers the paths and contents of
`test/plumbline/standard.exs` when present and every file under
`test/plumbline/behavior/` and `test/plumbline/fixtures/`. The lock itself stays outside that digest.
Adding, changing or removing a protected file causes `behavior.lock`
to fail. A matching digest still requires fresh test
results in CI. Supply the approved base lock independently. Review any
change to intended behavior with the maintainer.

## API protection at every standard

`mix plumbline.api.generate MyModule` creates an ExUnit contract in
`test/plumbline/api/`. Plumbline also finds existing `Plumbline.APICase`
tests anywhere under `test/plumbline/`. It uses contracts for its entry
module, plugin behaviour and API test macros.
The test compares declarations from the compiled module. A changed return
type produces a removed signature and an added signature. For an intentional
change, review the test diff with the source change.

CI runs the API cases separately in the test environment. The check runs
even when coverage is off. From Build, `mix plumbline.lock` can propose a
digest of the API test paths and contents. A maintainer approves the lock.
Use an independently supplied base lock in CI.
See [Capture a public API](../README.md#capture-a-public-api).

Two failures have distinct remedies.

- `api` means the contract check failed. Inspect the declaration diff and the
  ExUnit output. In the trial, changing the return type of `double/1` from
  `integer()` to `number()` failed CI at Build with coverage off and at Type checked with 100% coverage.
- `api.lock` means the set of contract files or their contents changed.
  Restore the approved tests or request review. Deleting the test failed CI
  at Build. Restoring the original test and code cleared the failure.

Both failures block lock proposals. The ladder still reports the standard
supported by its own checks. The API check covers the selected modules.
Deciding which modules belong to the public surface remains a maintainer decision.

## Proposed layers

The following ideas need trials before adoption.

| Layer | Evidence to collect | Regression to detect |
| --- | --- | --- |
| API scope | Compare the agreed public modules and value types with the identities of the contracts that ran. | Detect a missing module or untested declaration even if the file count stays the same. |
| Architecture | Use Reach to record component ownership, permitted dependencies, process and effect boundaries. Keep xref as the fast cycle check. | Report a forbidden edge with caller and callee. Detect a removed restriction even when no edge currently violates it. |
| Contract history | Compare active obligation IDs, promises and test bindings across revisions. | Flag a deleted, retired or rewritten obligation, a new exception, or a lost binding. Review genuine renames. A smaller set can still have 100% coverage. |

For a Jido component, select its public API, Reach layer and obligations together.
A component can own internal modules. Ownership alone never makes all their exports
public. For a library with one public module, start by protecting that module and the
public value types callers rely on.

## Additional evidence for higher assurance

Choose these checks when they address a concrete failure. A library can need release
checks at any standard. Keep investigation and experimental tools out of the default gate.

| Area | Trial | Evidence worth keeping |
| --- | --- | --- |
| Properties | Start with StreamData. Compare Hegel for reduction and replay. Evaluate PropCheck for stateful or concurrent behavior. | Property name, seed, case count, smallest failing input and replay command. Add the reduced case to regression tests. |
| Output fuzzing | Split ReqLLM streams across arbitrary boundaries, UTF-8 bytes and tool arguments. Repeat terminal events. Vary unknown fields, malformed JSON and truncated data. | Compare normalized buffered and streamed output. Check for one completion, preserved fields and a defined error or partial result. |
| Recovery | Generate Jido histories of start, signal, interruption, restart, restore and replay. Test state against a reference model. Consider external system fault testing separately. | Minimized sequence, observed state, expected state, seed and recovery trace. |
| Mutation | Run `mix plumbline.challenge` on demand. | Changed expression, detecting tests and reviewed reason for each survivor. A passing test alone cannot establish sensitivity to a defect. |
| Performance | Use Benchee for a specific hot path with fixed inputs and controlled runtime versions. | Repeated measurements, variance and an agreed regression limit. |
| Verification | Compare Burnish in `:same` mode in a review job. Investigate Lynx and Lean for small state transitions, retries, scheduling, normalization or serialization. | State the property, assumptions and proof scope. Separate proof, property test and syntax check results. Never treat a proposed rewrite as approval to edit. |

## When to run a check

| When | Work |
| --- | --- |
| Local change | Give fast feedback on compilation, formatting, static review, affected tests and component boundaries. |
| Pull request | Run the active standard, bounded generated tests, contract tests, docs, dependency audit and package build on supported runtimes. |
| Scheduled run | Expand fuzzing, mutation, shuffled ordering, concurrency, recovery and performance campaigns. Retain reproducible failures. |
| Release | Inspect archive contents. Install the built archive in a clean consumer. Exercise the minimum runtime, public API, examples, migrations and upgrades. Run live integrations only with explicit authority. |

The QA thread proposed Essential, Production, Library and High assurance profiles.
Use them as a checklist for selecting relevant evidence. Preserve one ordered ladder.
Keep installation simple. Review [VibeKit](https://github.com/elixir-vibe/vibe_kit)
and Igniter before introducing setup automation. Study [ExAST](https://github.com/elixir-vibe/ex_ast)
for structural comparisons, [ProgramFacts](https://github.com/elixir-vibe/program_facts)
for analysis fixtures and [Theoria](https://github.com/elixir-vibe/theoria) for proof research.

## How to admit a new layer

1. Pick one real defect in Plumbline or an isolated consumer. Record the cost and
   evidence from the unchanged package. Introduce the defect in the fixture and
   show the check catches it. Repair it and rerun.
2. Define the unit, scope, expected direction and stable identity. For example,
   dropping one old warning cannot pay for a different new warning. Separate a
   new standard version from a code regression.
3. Give the developer one actionable result with a reproduction command. In a
   future machine-readable report, include the revision, tool versions, check
   configuration, run status, findings, comparison with the approved base and
   missing evidence. Keep advisory findings visible.
4. Protect changes to the standard and its comparison inputs independently in CI.
   Require review for a weaker threshold, new exclusion, disabled check or changed
   contract. A passing feature branch cannot approve its own replacement baseline.
5. Document adoption, the cost of running it and how to recover from a false positive.
   Promote a check to required only after its evidence is repeatable.

## Research trail

The Elixir QA thread
recorded five Jido trials covering discovery, enforcement, deliberate defects,
generated cases and verification. The historical run reported 787 advisory Credo
findings and 246 Reach smells alongside passing configured checks. This is why
the report must expose advisory results separately. These counts describe that run.

- [Reach](https://github.com/elixir-vibe/reach), [Covenant](https://github.com/tools4imps/covenant), [ExDNA](https://github.com/elixir-vibe/ex_dna)
- [StreamData](https://github.com/whatyouhide/stream_data), [Hegel](https://hex.pm/packages/hegel_elixir), [PropCheck](https://github.com/alfert/propcheck)
- [Burnish design and limits](https://github.com/QuinnWilton/burnish/blob/main/docs/how-it-works.md), [Lynx](https://github.com/josevalim/lynx)

## Package structure rules

Run `mix plumbline.package_rules` in a compiled Mix project. The task compiles
the project when necessary. It prints sorted findings and fails on any gap.
Enable it in the existing ladder with `[package_rules: true]` in
`.plumbline.exs`. It belongs to **Documented**, immediately after Doctor.
This is an opt-in policy for projects that publish the contents of `guides/`.
The default assessment of existing projects stays unchanged.

| Finding | Condition for a pass |
| --- | --- |
| `groups_for_modules` | Every non-hidden Elixir module in the project's compile directory that passes the docs filter matches a configured group. Match by module, string, regular expression or metadata predicate in declaration order. |
| `extra_missing` | Every path in the resolved ExDoc extras is a regular file. |
| `guide_unlisted` | Each Markdown or Livebook file in `guides/` occurs in the extras. |
| `groups_for_extras` | Each listed guide matches a group by path or regular expression. |
| `example_index` | If the examples tree contains scripts or Livebooks, it has a README. |
| `example_in_lib` | No script or Livebook is under an examples directory in `lib/`. |
| `lesson_prefix` | The first two digits of a numbered lesson match its chapter. |
| `lesson_readme` and `lesson_command` | Each numbered lesson has a README that mentions a Mix test command. |
| `lesson_test` | A test file exists under the lesson or its mirror under `test/examples/`. |

Numbered lessons follow `examples/NN_chapter/NN_MM_lesson/`. This check
does not execute examples, verify links, inspect rendered ExDoc pages or
prove a test was selected. Projects that keep drafts under guides should
review the inventory before enabling it. The compiled module inventory can
differ from ExDoc's rendered inventory, especially for generated modules.

## Component and usage rules

Enable the `:inventory` step under **Documented** in `.plumbline.exs`.
Select only the requirements that apply to the package. This example uses
two fixed Jido components.

```elixir
[
  inventory: [
    enabled: true,
    components: ["Jido.Id", "Jido.Agent"],
    covenants: ["Jido.Id", "Jido.Agent"],
    usage_rules: true,
    load: true,
    bench: true
  ]
]
```

Run `mix plumbline.inventory` for the findings. The same settings apply
to `mix plumbline.ci`. Plumbline reads the current folder. The lists set
minimum requirements. New components are allowed. Removal or renaming of a
required component fails the check even if its page still exists.

| Input | What must be present |
| --- | --- |
| `components` | A table in `components.md` with each required name. Each linked first cell must have a unique name, a local nonempty Markdown page and a nonempty second cell. |
| `covenants` | For each named module, a file under `test/contracts/**/*.obligations.md` with the module in the opening `modules:` list, a level-three heading and a populated `- **must:**` line. |
| `usage_rules` | A root `usage-rules.md` with a title and at least one level-two section with text. If Mix declares `package[:files]`, a path or glob must include the file. |
| `load` | A literal `:load` tag on `@tag`, `@describetag` or `@moduletag` in `test/perf/**/*_test.exs`. |
| `bench` | The same tag check for `:bench` or a nonempty Elixir script that parses in `test/bench/**/*_bench.exs`. |

With inventory enabled, Plumbline also checks existing `components.md` and
`usage-rules.md` files. Set explicit requirements to detect file deletion.
An empty inventory fails. Use this row format in `components.md`.

```markdown
| Component | Owns |
| --- | --- |
| [`Jido.Id`](docs/components/id.md) | Identifier creation and validation. |
```

Write `usage-rules.md` for agents that use the package. Show the public
entry point, a working call and how to handle errors. Keep contributor
instructions in `AGENTS.md`. The check reads the file and the explicit
Mix file list. It does not inspect the final archive or judge the advice.

These are static checks. They do not prove that obligations have passing
tests, that the tags select runnable tests or that performance meets a limit.
Run the project's contract, load and benchmark suites for that evidence.

## Independent steps

The [step registry](../lib/plumbline/standards.ex) orders these results after
the five cumulative standards. Each enabled step has its own CI verdict.
A failure blocks CI even with an older lock. It leaves the measured
cumulative standard intact. Use [Tune's example](../README.md#run-six-independent-steps)
to configure the checks independently. The older `inventory` check remains
available. A static inventory pass cannot satisfy an execution step.

| Key | Required evidence | Where to investigate |
| --- | --- | --- |
| `api` | Every discovered contract file has a passing API test. Every configured module has a passing `public_api` test. | Review the expected declarations under `test/plumbline` against the compiled module. Check changes with the maintainer. |
| `examples` | At least one numbered lesson exists. Every `examples/NN_chapter/NN_MM_lesson` has a passing test tagged `:example` in the lesson or its mirror under `test/examples/`. | Check the reported directory and the example tag. The set comes from the current tree. |
| `usage_rules` | The root `usage-rules.md` has a title and a populated second-level section. An explicit Mix package file entry or glob includes the file. | Check `mix.exs` and the Markdown. This checks source configuration only. It does not execute Markdown or inspect the packaged archive. |
| `components` | The root `components.md` has linked table rows. Required names exist. Each linked name is unique and has a nonempty second cell and a local nonempty Markdown page. | Restore the missing row, ownership text or linked page. |
| `obligations` | Each local [behavior case](#behavior-protection-at-every-standard) has one passing test. Each `test/contracts/**/*.obligations.md` opens with a `modules:` list between `---` lines and has an ID. Each level-three heading starts with a unique ID and its section has a populated `- **must:**` line. Every required ID exists. Each Covenant ID has a passing test under `test/contracts` tagged with the same string. | Pair `### tune.I1` with `@tag obligation: "tune.I1"`. These are ExUnit conventions. No Covenant runtime is required. |
| `performance` | Separate passing ExUnit tests under `test/perf` carry `:load` and `:bench`. A single test with both tags cannot satisfy either requirement. | Keep the workload, correctness assertions and timing limits in the package tests. Plumbline verifies the results. It cannot judge whether a limit is useful. |

For the four execution steps, Plumbline runs a test process with seed 0.
A failed or skipped selected test, missing evidence or nonzero exit fails
the step. Use local fixtures. The performance step runs the two tagged
suites even when the normal test helper excludes them. Keep timing checks
off on hosts that cannot provide repeatable measurements.

Explicitly enable `api` and list required modules to detect deleted contracts.
Existing API files still activate the original mandatory API check when
no explicit API policy is enabled. The other steps default to off.

`mix plumbline --report --agent` reports the state of the saved assessment, the first
repair and six ordered rows with status and rerun command. Off and unverified
are distinct from pass. Run `mix plumbline --only obligations --agent` for
current findings. The JSON line includes a step ID, verdict, selected test
count, sorted findings and a repair hint on failure. Static checks have zero
tests. A focused failure returns a nonzero exit code. Run full CI after edits.

For obligations, `tests` includes all executed tests in the selected files.
`proofs` counts each passing named case once, including cases with extra tests.
It also counts passing bindings to unnamed obligations.
`obligations` includes missing required IDs. Check the findings for
unverified cases even when the total number of tests increases.

## Project checks

Keep release procedures, provider fixtures and catalog commands in the
host project. A configured plugin can use the default focused runner and
the same plan and decoder as CI. This keeps focused runs independent of
the saved assessment.

The [test suite step](../README.md#require-a-test-suite) checks the minimum
in each selected ExUnit file or each named scenario in that file. Plumbline
uses it for plugin resolution, execution, focused runs and the six named
cases of the suite decoder. Removing a file, skipping
a test or truncating a stream must fail this step. It stays required at
every standard. A test count alone cannot protect a specific assertion.
Use a named case for each behavior the project promises to keep.

## Optional checks in the catalog

Direct dependencies enable ExDNA and Reach in this order. Each is
a separate blocking check. The [commands](../README.md#check-optional-tools)
also appear in the repair suggestions. These checks do not raise the measured
standard. They test the current folder and do not compare it with a prior run.

The native obligations step reads the project standard and active promises in
`test/contracts/**/*.obligations.md`. Require explicit IDs to detect deleted
declarations. The legacy coverage JSON is generated output. Changes to contract
sources, `.ex_dna.exs` and `.reach.exs` invalidate local evidence.

### Mutation evidence

Run [a challenge](../guides/contracts.md#challenge-a-proof) outside ordinary CI.
The worker checks the original twice. It records the exact change, each test
that failed and the IDs those tests prove. An exception can detect a change
without demonstrating the intended assertion. Keep Tune's separate check for
a known defect and a specific assertion. A reviewed survivor stays in the
score. A timeout counts as a survivor. An invalid change has no score.

After CI passes, [proof strength](../guides/contracts.md#improve-a-passing-proof)
in the climb shows current detections per named case and surviving changes
per obligation. A complete challenge takes priority. A module selection
can supply advice for a standalone feature. Its scope stays visible.
Selecting individual changes with `--only` cannot earn strength credit.
Historical Covenant matrices carry no verified revision. None of these
reports changes the measured level or lock.

The [survivor list](../guides/contracts.md#sort-the-survivors) uses calls
observed during the original proof run and optional results from other
tests. Both signals help an agent decide where to look. Neither can
establish what the maintainer promised. The agent must show a specific
wrong result for an existing requirement or stop and report the gap.

In a second trial, an agent received two passing features and no hint
about which proof to edit. The climb identified the change from `>= 50`
to `> 50` in the delivery fee rule. The agent added checks at $49 and $50.
Detection rose from 5 to 10 of the same 10 changes. The other feature
stayed at 5 of 5. Only the delivery test changed.

StreamData and Benchee supply measurements through tests. The dependency
declaration alone gives no evidence of tested properties or performance.
