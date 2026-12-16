# Working on Plumbline

Start with `mix plumbline` in the package root. Read the enabled checks,
their settings and the reasons for disabled checks. Use the same Mix
environment as CI. See the [README](README.md) for installation and usage.

## Work from the ladder

Use `mix plumbline.climb` for up to five actions in priority order. Use
`mix plumbline.climb --limit N` with a positive integer to select a batch
you can verify in one round. Run `mix plumbline.ci` after each round or
when the evidence is missing or stale. Keep the
[public API](lib/plumbline.ex) and the Mix commands consistent.

Read [Climbing the quality ladder](docs/quality-ladder.md) before adding a
layer. It records the Elixir QA ideas, the evidence each layer needs, and
the order for trying a check in Plumbline and an isolated consumer. Update
the note when an experiment becomes a supported check.

Treat `test/plumbline/standard.lock` as a maintainer decision. Use
`mix plumbline.lock` to preview the proposed protection. Use
`mix plumbline.lock --write` only when authorized to update the file for
Git review. Local runs use the file immediately. Maintainers approve changes.
CI can use `PLUMBLINE_BASE_LOCK` to compare against an independent copy of
the approved lock.

Check the API line separately at every standard. CI runs the contracts even
with coverage off. For `api`, read the diff with `mix test test/plumbline`.
For `standard.lock`, restore the required checks or fix the reported gaps.
For `api.lock`, review changes to the public API tests in `test/plumbline/api/`.
For `behavior.lock`, review `test/plumbline/standard.exs` and the files under
`test/plumbline/behavior/` and `test/plumbline/fixtures/`. Never regenerate
tests to make a change pass.

With no lock, every enabled check is required. After approval, CI enforces
the requirements through the approved standard, API contracts and standalone
checks. Higher checks are advisory. Report the CI exit code, measured
standard, protected standard and first gap.

Run `mix plumbline.ci` after each change. Read `mix plumbline --report`. If the
preview shows stronger protection, propose it for review. Use
`mix plumbline.lock --through readable` to preview a specific standard.
Keep higher checks on. A proposal never takes a repair slot.

## Keep the commands consistent

- `mix plumbline` runs a fresh assessment. Use `mix plumbline --report`
  to read the last matching result without running checks. Never report an enabled check as passed.
- `mix plumbline.ci` runs the checks. Use [Plumbline.Plan](lib/plumbline/plan.ex)
  for both commands. Use [Plumbline.Ladder](lib/plumbline/ladder.ex) to
  classify each result. Keep fixes out of CI.
- `mix plumbline.climb` lists repairs from the last matching assessment.
  `mix plumbline.lock` uses the same evidence. Only `--write` updates the lock.
- `mix plumbline.fix` is planned. Only automate edits with explicit,
  deterministic rules. Leave ambiguous cases for review. Do not use a
  model to generate fixes.

## Change a check

- Use [Plumbline.Standards](lib/plumbline/standards.ex) for the order,
  names, checks and repair text. Use names in locks, reports and commands.
  Test the effect of changes on existing requirements.
- Use [Plumbline.Plugin](lib/plumbline/plugin.ex). Keep callbacks free of
  side effects. Discover plugins from direct dependencies in the active
  Mix environment. Use `.plumbline.exs` only for overrides.
- For changes to detection or settings, test the report and the commands
  that CI runs. For new Credo rules, update the [rule catalog](docs/credo.md)
  with the source, author and license.
- For each automatic fix, test the exact edit, a case that must stay
  unchanged and a second run that produces no further changes.

## Verify changes

Run `mix test` and `mix plumbline.ci` after code changes. When a change
affects discovery, also check a consumer package with Plumbline installed
as a dependency. Report any checks that failed or did not run.
