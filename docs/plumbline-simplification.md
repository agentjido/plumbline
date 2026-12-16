# Plumbline simplification plan

## Second pass implemented locally

Give each module one reason to change. A change to a repair message must
never change a CI decision. A new local Credo rule should require one rule
file and one entry in the existing rule list. Keep the public module names,
one plugin behaviour, automatic defaults and one-line project additions.

This pass builds on the first pass below. Keep separate modules when they
change for different reasons.

### Decide the verdict first

[Ladder](../lib/plumbline/ladder.ex) now decides the measured level from
policy gaps and process results. It also decides API and independent check
status. [Report](../lib/plumbline/report.ex) receives those decisions and
uses Repairs to describe the problems. A change to advice cannot remove a
failure from the verdict.

Use the same evaluation for fresh and saved observations. Keep
`Ladder.evaluate/4` as the entry point. Compute the verdict before building
any messages. Pass the finished assessment to the existing report builder.
Use ordinary values and functions. No new behaviour, registry or data format
is needed.

| Owner | Change it when |
| --- | --- |
| [Standards](../lib/plumbline/standards.ex) | The order, required settings, thresholds or check membership change. |
| Ladder | The rules for interpreting observations, missing results, advisories or API protection change. It owns the final failures and measured level. |
| [Repairs](../lib/plumbline/repairs.ex) | Guidance, priority or duplicate handling changes. It translates known problems into actions. |
| Report | The human, agent or climb display changes. It preserves the verdict and public result fields. |
| [Lock](../lib/plumbline/lock.ex) | The accepted format or the rules for proposing stronger protection change. |

### Catalog responsibilities

Keep [Catalog](../lib/plumbline/catalog.ex) as the single list of built-in
providers, aliases and activation rules. Deleting it would spread the same
lookup across the public plugin helpers, planning and command previews.

- [Plan](../lib/plumbline/plan.ex) selects checks for one project. It reads
  overrides once and resolves them against the defaults and direct dependencies.
- [Evidence](../lib/plumbline/evidence.ex) owns common input paths, ignored
  outputs and the fingerprint algorithm. Move `inputs/0` and `generated?/1`
  there. Keep provider and rule identity lookup in Catalog.
- Move the display-only `detected/2` helper to Report. The
  [human command](../lib/mix/tasks/plumbline.ex) calls it with the project
  settings and dependencies. Keep tool names out of the command itself.
- Keep focused execution in the relevant provider. Use Catalog only to select
  it. Keep the existing command names and avoid another dispatch layer.

### File layout

| Previous location | Decision |
| --- | --- |
| `plugin.ex` | Keep the public behaviour and its contracted helpers. |
| `plugin/{context,execution,observation,spec}.ex` | The four types live in [contract/](../lib/plumbline/contract/). Keep each `Plumbline.Plugin.*` name and its own validation. |
| `plugin/resolver.ex` | [plugin_resolver.ex](../lib/plumbline/plugin_resolver.ex) keeps the original module name. It chooses and validates callbacks. |
| `plugins/` | Keep built-in implementations here. A new repository plugin needs no entry in this directory. |
| `credo/check/refactor/max_file_length.ex` | [credo/max_file_length.ex](../lib/plumbline/credo/max_file_length.ex) keeps the full module name for exclusions. See the [rule catalog](credo.md). Give each future rule one file here. |
| `credo.ex`, `plugins/credo.ex`, `plugins/maintainability.ex` | Keep rule composition, the host command and the local contribution distinct. The small contribution implements the same callback as other packs. Preserve both configuration keys and the single extra pass. |
| Runner and Executor | Keep separate. Runner coordinates a run. Executor owns a single child process, its environment, result file and cleanup. |
| API, APICase and TestEvents | Keep separate. They inspect compiled declarations, define the public test macros and capture ExUnit events respectively. |

The six moved modules retain their original names for callers. Credo's
`ModuleFilename` rule expects the old paths. Each moved declaration has a
one-line exception for that rule. The [layout test](../test/plumbline/engine_boundary_test.exs)
checks the exact module and path pairs. The rule stays active elsewhere.

For direct callers of internal helpers, use `Report.detected/2` for the
display list. Evidence now owns the common input patterns and exclusions
privately. Use `Plumbline.report/0` for the finished result. Its builder
`Report.complete/2` now takes the verdict and history.

### Implementation order and verification

The steps below record the implementation order and the checks for future
changes. The maintainer decides on public contract changes, approval of
the lock and publication.

| Step | Change | Direct check |
| --- | --- | --- |
| 1 | Record current outputs and add tests for verdict ownership. | Use the [ladder tests](../test/plumbline/ladder_test.exs) to exercise failed checks with no findings, relaxed settings, stale results and a changed API digest. Record the current failures and measured levels. |
| 2 | Decide each standard from the policy gap and observed exit status. Generate repair text afterward. | An empty repair list cannot hide a failure. A passing command with a relaxed Xref setting still misses Build. An optional disabled check keeps its current treatment. |
| 3 | Move API and practice status decisions from Report into Ladder. | A changed digest gives `api.lock`. Missing protected API evidence on a measured run gives `api`. A stale report cannot support a proposal. |
| 4 | Move the common input rules into Evidence. | A source edit invalidates results. A lock-only change permits reassessment. A changed decoder invalidates results even when the command stays the same. |
| 5 | Move display detection to Report. Keep the Catalog calls that isolate Plan from concrete providers. | Compare default, one-line and direct-dependency plans. Check help, detection output and all focused commands. No focused run may replace saved full-run evidence. |
| 6 | Move the four contract files and resolver. | Compile from a clean build. Run the [plugin contract](../test/plumbline/plumbline/plugin_test.exs) unchanged and compile a consumer using the existing aliases. |
| 7 | Flatten the Credo rule path and update links. | Test 1,500 and 1,501 lines. Add a second rule in a disposable copy. Excluding it must leave the limit and host Credo command active. |

After each step run its focused checks and `MIX_ENV=test mix plumbline.ci`.
After steps 3, 5 and 7 compare fresh and saved reports, failure IDs, repair
order and lock proposals. Run the [engine boundary tests](../test/plumbline/engine_boundary_test.exs)
without weakening the checks for concrete imports, identifiers or cycles.

Finish with `MIX_ENV=test mix test`, `MIX_ENV=test mix test test/plumbline`,
a clean consumer build and `MIX_ENV=test mix plumbline.climb`. Require the
same API digest, ten project commands and 29 rules as the first pass.
Preserve the `plumbline 1` format. If a check fails, isolate that step,
restore its previous behavior and rerun CI. Leave `plumbline.lock` untouched.

## First pass implemented locally

`Plan.current/0` reads the project once. `Runner` executes each selected
check. `Ladder.evaluate/4` uses the same plan for fresh and saved results.
`Report` formats the assessment. A focused check uses the selected settings
and leaves the full run intact. Its agent output starts with JSON, even
when Mix switches projects.

The implementation reduced production code from 4,047 to 3,698 lines and
from 59 to 52 source modules. Static imports between distinct modules fell
from 93 to 78. No cycle remains in the compiled imports. The Mix lock now
lists 14 packages. The ten checks and 29 Credo rules in this repository
kept their order and settings. Local Tune replay requires a separate Tune
installation.

### Migration from `92c3d8d`

- [Plan](../lib/plumbline/plan.ex) now owns configuration and discovery.
  [Report](../lib/plumbline/report.ex) owns the climb display. Use
  `Plumbline.report/0` and `Plumbline.climb/0` or `climb/1` for these results.
- The third element of an executable entry in `report.plan` is now a
  `Plumbline.Plugin.Spec`. It can contain environment values. Keep it local.
  Use `Plumbline.checks/0` for command tuples and `--agent` for JSON.
- The internal `CoverageReport`, `DoctorReporter`, `Inventory`, `PackageRules`
  and `Practices` modules moved into the corresponding providers under
  `Plumbline.Plugins`. The provider names are `Coverage`, `Doctor`,
  `Inventory`, `PackageRules` and `Practice`. The Mix commands stay the same.
- `Ladder.evaluate/4` takes complete observations. The old `Ladder.assess`
  and `Report.legacy` conversions and the forwarding helpers in `Plan` are gone.
  Use `Plumbline.ci/0` for a fresh assessment.
- Run `mix plumbline.ci` once after the update. Use `cover/plumbline-run.json`
  for a complete run. Plumbline ignores `cover/plumbline.txt`. A stale report
  can show `previous_coverage` while current `coverage` stays `nil`.
