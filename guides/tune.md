# Migrate 0.9 Mix commands

Run `mix plumbline` to enforce the
standard and `mix plumbline.climb` to find the next action. Use
`mix plumbline.mutate` for mutation evidence and `mix plumbline.llm`
for [opt-in reviews](getting-started.md#review-a-question).

| Previous command | Current workflow |
| --- | --- |
| `mix plumbline.ci` | Use `mix plumbline` locally and in CI. Check its exit status. |
| `mix plumbline.step` | Run `mix plumbline --only CHECK`. This includes prerequisites. |
| `mix plumbline.coverage` | Select a [coverage check](getting-started.md#share-test-evidence) and run `mix plumbline --only coverage`. |
| `mix plumbline.package_rules` and `mix plumbline.inventory` | Select the plugin in the standard and run `mix plumbline --only package_rules` or `mix plumbline --only inventory`. |
| `mix plumbline.api.generate` and `mix plumbline.api.check` | Review declarations in [APICase](contracts.md) and verify them with `mix plumbline --only public_api`. |
| `mix plumbline.behavior` | Select `:behavior` and run `mix plumbline --only behavior`. |
| `mix plumbline.challenge` | Define a [target](getting-started.md#test-a-mutation) and run `mix plumbline.mutate NAME`. |
| `mix plumbline.github` | Configure [read-only GitHub checks](github.md). Apply settings changes separately. |
| `mix plumbline.init` and `mix plumbline.lock` | Review and commit the list in `.plumbline.exs` and the contract tests. Run [`mix plumbline.ratchet`](ci-and-locks.md#ratchet-the-standard-against-the-base-branch) from the base branch to block loosening. |
| `mix plumbline.tune` | Use the measurements and recommendations in `mix plumbline.climb --agent`. Historical comparisons have no direct replacement. |

## Verify one change

Run `mix plumbline.climb --agent --limit 1`. Match the first gap to its
check by ID. Inspect its evidence and read the suggested change. Run the
argument list in `verify` after the fix. A focused check leaves the last
full assessment intact. Finish with `mix plumbline`.

A successful climb command can report a failed assessment. Use the
[CI verdict](ci-and-locks.md) to decide whether a change passes.
