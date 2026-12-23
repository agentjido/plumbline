# Documentation intake

Use the [documentation workflow](../AGENTS.md) to review new material.
Paths in the log start at the project root. Keep one row per source.

## Candidate review on 2026-12-23

| Source | Destination | Status | Review |
| --- | --- | --- | --- |
| 1.0 rewrite | [Migration](../../guides/overview.md#migrate-from-the-09-project-api) and [commands](../../guides/tune.md) | placed | Updated installation, CI, contract examples and the assessment flow. The earlier prototype notes below are historical. |

## Review on 2026-12-22

| Source | Destination | Status | Review |
| --- | --- | --- | --- |
| Built-in mutation, HTTP and GitHub plugins | [Sources](../../guides/sources.md) | placed | Checked shared facts, missing evidence and transport errors. Compared GitHub readings with Keeper on the same revision. |
| One evaluation path for Plumbline | [Assessment](../reference/assessment.md) | placed | Traced the core, project checks, Tune, GitHub and HTTP. Checked the boundaries with the engine and ladder tests. |
| Plumbline 1.0 API and simplification request | [Plan](../plans/plumbline-1-0.md) | placed | Traced callers, migrated project checks and replayed the saved Keeper results. The plan records local verification. |

## Native contract verification on 2026-12-17

| Source | Destination | Status | Review |
| --- | --- | --- | --- |
| 0.7.0 migration request | [Plan](../plans/own-contract-verification.md) | placed | Recorded the checks required before removing Covenant. |
| `llmdb-mutation-parity.md` | [LLMDB results](../lessons/llmdb-mutation-parity.md) | placed | Compared full reports, proof identities and survivor IDs before and after migration. |

## Review on 2026-12-17

All three documents passed through `docs/inbox/docs/` under their original
names. The archive preserves the source text and links to current guidance.

| Source | Destination | Status | Review |
| --- | --- | --- | --- |
| `docs/design-draft.md` | [Interface draft](../archive/design-draft.md) | placed | The proposed setup options differ from the [Mix command](../../lib/mix/tasks/plumbline.ex). |
| `docs/plumbline-plan.md` | [Plumbline plan](../archive/plumbline-plan.md) | placed | Formerly `PLUMBLINE_PLAN.md` at the project root. The [guides](../../guides/overview.md) cover current use. The experiment remains a proposal. |
| `docs/plumbline-simplification.md` | [Simplification plan](../archive/plumbline-simplification.md) | placed | Preserved the earlier migration notes. Checked the [current assessment flow](../reference/assessment.md) against the code and tests. |

## Files kept in place on 2026-12-17

| Path | Reason |
| --- | --- |
| `README.md`, `AGENTS.md`, `LICENSE` | Project entry point, contributor instructions and license. |
| `guides/overview.md`, `guides/getting-started.md`, `guides/tune.md`, `guides/contracts.md`, `guides/ci-and-locks.md` | [Mix](../../mix.exs) includes the guides in the package and lists them as ExDoc extras. |
| `docs/credo.md`, `docs/quality-ladder.md` | The package file list, contributor instructions and README use these paths. |
| `docs/portfolio/` | The [ignore rules](../../.gitignore) exclude local research and its supporting files from the repository. |
