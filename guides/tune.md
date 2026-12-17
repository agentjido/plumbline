# Measure changes with Tune

Tune prints one JSON report. You choose the edits. Keep the obligations
and checks fixed.

## Run a Credo loop

Use the same Mix environment and settings for both runs. Store the reports
outside the repository.

```sh
reports=$(mktemp -d)
mix compile
mix plumbline.tune --agent --only credo > "$reports/base.json"
# Edit the code. Do not change .plumbline.exs or .credo.exs.
mix plumbline.tune --agent --only credo --against "$reports/base.json" \
  > "$reports/next.json"
jq '.comparison.status, (.objectives[]
    | {status, current, gap, delta, incomparable, findings, preservation})' \
  "$reports/next.json"
```

## Decide when progress counts

Count Credo progress when all three conditions hold.

- `comparison.status` is `comparable` and `incomparable` is empty.
- `delta` is a negative number. A null delta has no valid comparison.
- `preservation.status` is `pass` and `regressions` is empty.

A smaller count can hide a new finding. Compare the IDs in `findings.added`
and `findings.removed`. A delta of -1 with one added finding fails
`no_new_findings`. Fix or revert that edit.

The status is `pass` only when `gap` is 0. The status `unverified` means
missing or conflicting evidence. Do not count it as zero or as a pass.

## Choose the scope

`--only credo` leaves `complete` null. `--through readable` runs Build,
Readable, the test suite and the independent checks and sets `target_met`.
A run without `--only` or `--through` is the full assessment. Only a full
run can return `complete: true`. Run `mix plumbline.ci` to enforce the
approved requirements. See
[CI and locks](ci-and-locks.md) and [contracts](contracts.md).

## Report the result

Report the scope, comparison status, delta, changed findings and preservation
status. A Credo result does not show that the tests pass.
