# Reuse of evidence for focused checks

Focused checks keep collecting fresh evidence. Reusing a prerequisite saves
under one second for checks that need `compile`. For checks that need `test`,
the prerequisite is the whole run, and climb already reuses the full report.
No local fingerprint can show that a reused pass is still correct.

- **Purpose.** Record the result of [issue #40](https://github.com/agentjido/plumbline/issues/40).
- **Status.** Measured. The maintainer decides whether to close the issue.
- **Reviewed.** 2026-12-26 on commit `bf0ab2e` with Elixir 1.20.2, OTP 29 and Lean 4.36.0.

## Prerequisites cost little or everything

Each focused command ran on the same unchanged checkout with a warm build.
All runs exited 0. Repeated runs reported identical statuses, measurements
and prerequisite decisions.

| Command | Runs | Total | Prerequisite | Share |
| --- | --- | --- | --- | --- |
| `mix plumbline --only public_api --agent` | 3 | 1.51–1.61 s | `compile` 690–767 ms | about 47% |
| `mix plumbline --only coverage --agent` | 2 | 28.7–28.9 s | `test` 28.0–28.2 s | about 98% |
| `mix plumbline --agent` | 1 | 48.6 s | all 15 observations | 100% |
| `mix plumbline.climb --agent` (reused) | 2 | 0.76–0.78 s | none | 0% |

Coverage comes from the same test run as `project.test`. Reusing that
prerequisite would therefore reuse the coverage result as well. Climb
already offers that reuse when the full report matches. It returned
the same report as the full assessment in 0.78 s.

## The fingerprint cannot see every input

Climb reused a stale pass on `bf0ab2e` after each of these changes. The
probe ran a full assessment and then climb, with no other change.

| Change | Before | After this change |
| --- | --- | --- |
| Edit or delete a root file such as `LICENSE` or `data.json` | reused | fresh |
| Add `.tool-versions` | reused | fresh |
| Edit `.github/workflows/release.yml`, which this project's tests read | reused | fresh |
| Prepend a directory to `PATH` | reused | fresh |
| Set `LANG=C` or `ERL_AFLAGS` | reused | fresh |
| Change `INVOCATION_ID` | reused | reused |

The last row is intended. In an Amp orb, `INVOCATION_ID` and
`SUDO_COMMAND` change on every command. A fingerprint of every variable
would never match, so climb hashes only variables that select or configure
the toolchain. A variable or data directory that a test reads outside the
hashed paths can still change a result. A reinstalled tool at the same path
can too. Those inputs remain uncertain, so focused checks stay fresh.

## Repeat the measurement

```sh
mix plumbline --agent
mix plumbline.climb --agent
for i in 1 2 3; do time mix plumbline --only public_api --agent >/dev/null; done
for i in 1 2; do time mix plumbline --only coverage --agent >/dev/null; done
echo "# probe" >> .github/workflows/release.yml
mix plumbline.climb --agent 2>&1 >/dev/null | grep -c '^Finished'
git checkout -- .github/workflows/release.yml
```

The last count is 0 when climb reuses the report and 15 when it runs the
checks. The test
[root files, workflows and toolchain variables invalidate reuse](../../test/plumbline/evidence_test.exs)
covers each row of the table above.
