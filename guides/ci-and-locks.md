# Enforce a standard in CI

Without a lock, CI requires every enabled check. With a lock, CI enforces
the approved standard and independent checks. Higher checks are advisory.

## Run only required checks on pull requests

Use `mix plumbline.ci --required` when CI also runs the test suite separately.
This command reads the same lock and checks `PLUMBLINE_BASE_LOCK` when set.
It runs every enabled check through the approved standard and every independent
check, including API and behavior contracts. Without a lock it runs all checks.

For example, a Readable lock skips coverage, Doctor and Dialyzer when these
checks belong to higher standards. A Tested lock still requires coverage and
enforces the locked floor. Keep separate CI checks for any higher standard
tools that your project requires. If coverage is skipped, it cannot detect
test failures.

A partial run leaves the last full report unchanged. Run `mix plumbline.ci`
on the default branch and before using `mix plumbline.climb` or proposing
a lock. A full run refreshes the saved evidence.

## Preview a lock

Measure the checkout and preview the version 2 lock. The project must
reach at least Build. If `Measured` shows `none`, run `mix plumbline.climb`
and resolve the first gap. See [Getting started](getting-started.md).

```sh
mix plumbline.ci
mix plumbline.lock
```

The proposed `test/plumbline/standard.lock` starts with `plumbline 2`.
Check the standard, coverage floor, checks, obligation IDs and file digests.
The preview writes no files.

## Approve a lock

Write the proposal only with maintainer authority.

```sh
mix plumbline.lock --write
```

The file takes effect locally at once. A maintainer reviews the diff in Git
and approves the merge.

## Compare with a trusted base

Once the base has a lock, fetch the approved revision. Set `BASE_SHA` to
its commit ID. Keep the trusted copy outside the checkout.

```sh
set -eu
base=$(mktemp)
git show "${BASE_SHA}:test/plumbline/standard.lock" > "$base"
PLUMBLINE_BASE_LOCK="$base" mix plumbline.ci
```

A missing or invalid base file fails the check. The local lock must retain
the approved digests and meet the approved standard and coverage floor.

## Act on changed results

`mix plumbline.ci` exits 0 on success and 1 on failure. Read the details.

```sh
mix plumbline --report
mix plumbline.climb
```

Fix a regression in the code. For a changed `api` or `behavior` contract,
restore the approved files or request review. Never regenerate tests to pass
CI. When the measured standard rises, preview a stronger lock for review.
