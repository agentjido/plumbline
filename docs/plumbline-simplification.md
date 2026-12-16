# Plumbline simplification plan

Keep the versioned defaults, automatic discovery, one-line project additions and
the single [plugin behaviour](../lib/plumbline/plugin.ex). A user must get the
same decision from a fresh run and a matching saved run. Keep distinct check
IDs when two plugins request the same command.

## Starting point

At `92c3d8d`, `lib/` had 4,047 lines across 59 modules. The Mix lock
listed 36 packages. The assessment measured Type checked at 93.60% with
three passing API contracts and no accepted lock.

The report converted commands into display tuples.
Reusing those tuples with the same ten results lost the Xref and Credo settings
and the measured standard. The compiled module imports also formed one cycle
group with seven members. A separate coverage file could describe a different
run. Tune supplied 22 development dependencies including itself, with no
calls from the compiled library.

## Implementation order

| Step | Change | Acceptance check |
| --- | --- | --- |
| 1 | Capture the baseline and reproduce the two design faults. | Preserve command order, settings, rule IDs and the API digest. Show the lost standard and the cycle before changes. |
| 2 | Use one command specification through resolution, execution and assessment. Keep command tuples at the simple plugin and preview interfaces. | Reassess the returned plan with the same observations. Require identical decisions, including with relaxed Xref settings and locked coverage. |
| 3 | Resolve configuration once. Pass selected inputs into focused checks. Look up modules directly in the catalog. | Check all compiled library imports for cycles. Run coverage, API and component checks in isolation. |
| 4 | Remove the old measurement adapter. Use the existing test helper to supply complete observations. | Compare failures, advisories, actions and API results across every lock level. Keep the exact public declarations. |
| 5 | Store coverage in the atomic full-run evidence only. | Verify invalid totals, overlapping runs, stale evidence and focused checks. A previous value must never satisfy a new lock. |
| 6 | Drop Tune from development and test dependencies. Keep the six Credo packages used to check the rule catalog. | Verify a clean build against the reduced lock and compare the selected checks and rules. |
| 7 | Combine duplicate option handling, artifact readers and practice selection. Cut forwarding functions. | Preserve automatic API checks, all six independent checks, inventory settings and the difference between static records and executed tests. |
| 8 | Verify the complete package and an isolated consumer. | Require passing tests and local CI, no gaps, matching reports, unchanged API digest and no accepted lock change. |

Check each group of related changes with focused tests and
`MIX_ENV=test mix plumbline.ci`. Use `mix test`, `mix test test/plumbline`,
`mix plumbline --report`, `mix plumbline --report --agent` and
`mix plumbline.climb` for the final comparison. Check the consumer with no
configuration, a project plugin and a direct dependency. Confirm that a
standalone failure blocks a proposal and that changed inputs invalidate evidence.

## Result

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

## Migration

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

## Limits and recovery

Aim for 3,500 to 3,700 production lines. Count all physical lines in `lib/**/*.ex`.
Preserve checks, test cases and diagnostics even if further cuts would save lines.
Keep the published commands, the public contracts under `test/plumbline`, the
`plumbline 1` lock and the rule order in [plumbline.credo](credo.md). Keep
`review/2` as a command status callback. Use `ci/0` for decoded results.

Only a maintainer can approve a new `plumbline.lock`. If a change breaks a
supported caller, restore that behavior before the next step. To roll back,
restore the source and its matching `mix.lock` together. Run CI again to
replace local evidence.
