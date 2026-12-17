# Plumbline documentation instructions

## Documentation workflow

Use the [index](README.md) to find the page that answers the reader's
question. Follow the [project instructions](../AGENTS.md) and the
[project role](ROLE.md). Keep unrelated changes intact.

### Choose a location

Paths are relative to this directory. Create a category only when it has a page.

| Location | What belongs here |
| --- | --- |
| [`../guides/`](../guides/overview.md) | Public instructions for package users. ExDoc lists these files in [`mix.exs`](../mix.exs). |
| [`quality-ladder.md`](quality-ladder.md) and [`credo.md`](credo.md) | The package includes both references at these paths. Keep rule credits, sources and licenses. |
| `reference/` | Current behavior and implementation details for contributors. |
| `decisions/` | Approved choices, reasons and consequences. |
| `plans/` | Proposed work, scope and acceptance criteria. |
| `lessons/` | Findings that others can verify and reuse. |
| `archive/` | Historical material. Identify the source and link to current guidance. |

### Collect and review

1. Put new notes in `inbox/`. Preserve their original paths under that
   directory. Record the source, date, destination and status in the
   [intake log](inbox/README.md). Preserve both copies if names conflict.
2. Treat notes as unverified. Check claims against source, tests, package
   settings and maintainer decisions. Separate proposals from current behavior.
3. Update the existing page when possible. Give each reviewed page a title,
   purpose, status, review date and links to evidence. Use lowercase names
   with hyphens for new topics. Keep public paths stable.
4. Move reviewed material and its assets together. Check the file contents,
   repair links and update the index and intake log. Keep historical sources
   in the archive. Record a blocker, owner and next action for any item
   that cannot be placed safely.

### Check the result

Check relative links and headings from each changed page. Check the package
file list and ExDoc extras before moving a public file. Run
`mix docs --warnings-as-errors` to verify the guides. Follow the project
checks in [AGENTS.md](../AGENTS.md). Keep existing records on later reviews.
A clear inbox contains only its intake log.
