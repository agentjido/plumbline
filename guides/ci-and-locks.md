# Run Plumbline in CI

Use the same command locally and in CI. Commit `.plumbline.exs` to share
the checks and thresholds. If the file is absent, Plumbline uses the
[application default](getting-started.md#select-checks).

```sh
mix deps.get --check-locked
mix plumbline
```

The first command checks the Mix dependency versions in `mix.lock`.
The second runs the selected checks, prints the full assessment and exits
according to `Plumbline.Assessment.passed?/1`.

| Result | Exit status |
| --- | ---: |
| All requirements pass | 0 |
| Only saved model reviews are incomplete or have findings | 0 |
| A required check has unresolved drift | 1 |
| A required check lacks evidence | 1 |

An active exception can excuse known drift. It cannot excuse missing
evidence. The summary counts checks. The breakdown lists model reviews separately. Use the verdict
to decide whether the job passes.

## Read the result

`mix plumbline --agent` writes one JSON report with the same exit status.
The report is always the last line of stdout. Do not parse all of stdout
as JSON: Mix prints build messages such as `==> plumbline` to stdout
before the task starts whenever it compiles a dependency. Compiling
first does not prevent this. Elixir 1.18 can regenerate a path
dependency's `.app` on the next command. To preserve the output on
failure, redirect stdout and read its last line.

```sh
mix compile --warnings-as-errors
report_dir=$(mktemp -d)
mix plumbline --agent > "$report_dir/plumbline.out"
tail -n 1 "$report_dir/plumbline.out" > "$report_dir/plumbline.json"
```

Keep redirected output outside the project. Plumbline checks every root file
for changes before it reuses a report.

`mix plumbline.climb --agent --limit 1` lists the first available repair
and keeps all measurements. It reuses a matching local assessment or runs
the checks again. Use `--fresh` to force another run. A completed climb
exits 0 even if the report has `"passed": false`.

Custom checks require a new assessment by default. You can
[declare a local check](getting-started.md#reuse-a-local-check) for reuse.
GitHub, HTTP, performance and imported test evidence always require a new reading.

Use `mix plumbline --only credo` for [focused verification](getting-started.md#verify-a-repair).
The exit status covers the selection and its prerequisites. CI uses the
full command to enforce all requirements.

## Split the assessment across jobs

A long suite and Dialyzer can run in parallel jobs. Give each slow check
its own job with `--from`, and run everything else in one job with
`--except` and the same selectors:

```yaml
strategy:
  fail-fast: false
  matrix:
    part: ["--from test", "--from dialyzer", "--except test --except dialyzer"]
steps:
  - run: mix plumbline ${{ matrix.part }}
```

`--from test` runs `project.test`, every check that requires it, directly or
through another check, and their prerequisites. The suite runs once for all
of them. `--except` runs every check that the matching `--from` jobs do not.
Together the jobs cover the standard, and a check you add later lands in one
of them. A shared prerequisite such as `compile` can run in more than one job.
Require every job to pass. A split run leaves the saved full report unchanged.

## Ratchet the standard against the base branch

`mix plumbline` checks the project against its own `.plumbline.exs`, so a
change that lowers a floor passes it. The ratchet compares the standard of
a pull request with the standard of its base commit. It replaces the 0.9
`standard.lock` and stores no digest.

```sh
mix plumbline.ratchet --base origin/main --pr 42
```

The ratchet evaluates each side and compares the required checks, the
recorded exceptions and the API contracts. Model reviews do not affect the verdict.

Each side loads its own Mix configuration in the current environment.
If `.plumbline.exs` is absent, the ratchet uses the
[application default](getting-started.md#configure-the-default).
It reads `test_coverage[:ignore_modules]` in the test environment,
the same environment that collects coverage.

| Change | Result |
| --- | --- |
| Add a required check, raise a floor, lower a maximum, add a scenario, test file or API contract | Passes |
| Remove a skip or an ignore | Passes |
| Remove a check or replace it with a review, lower a floor, remove a scenario or test file | Needs an approval |
| Add a lesson skip, a coverage `ignore_modules` entry or a Doctor ignore | Needs an approval |
| Change a check's provider, options, fact or selection in a way the ratchet cannot order | Needs an approval |
| Remove or change an API declaration, a contract or an `@deny` rule | Needs an approval. A breaking change also needs a version bump |

Adding a scenario before an existing one can change its line number.
The ratchet ignores the line number and compares the scenario title
and steps. Adding the first scenario minimum strengthens a test suite.
Removing the last minimum needs approval.

Each loosening fails unless the pull request adds
`test/plumbline/approvals/<PR number>.standard`. Copy each `↓` and `!` line
from the ratchet output after `change:` and give one reason. Copy quoted
multiline declarations exactly, including the escaped line breaks. Merging the
file approves the change.

```text
reason: The parser rewrite lands in two pull requests. #57 restores 90.
change: check project.coverage: min 90 -> min 85
```

The file must name every loosening and nothing else. A breaking API change
needs a new major version, a new minor version before 1.0, or a later
prerelease of the same unreleased major version. For example, a breaking
change after `1.0.0-rc.3` can go into `1.0.0-rc.4` or `2.0.0`. It cannot
go directly into `1.0.0`, `1.0.1` or `1.1.0`.

### Run it from the base branch

The ratchet protects the standard only if the pull request cannot change
the code that compares it. Run it with `pull_request_target`, which uses
the workflow file and the code of the base branch. Compare the merge commit
with its first parent. A rewound or stale branch then cannot pick an older
base.

```yaml
name: Ratchet
on:
  pull_request_target:
    types: [opened, synchronize, reopened, edited]
permissions:
  contents: read
jobs:
  ratchet:
    name: Plumbline ratchet
    runs-on: ubuntu-24.04
    env:
      PR: ${{ github.event.pull_request.number }}
      BASE: ${{ github.event.pull_request.base.ref }}
    steps:
      # Check out the base branch. Never check out the pull request here.
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.base.ref }}
          persist-credentials: false
      - uses: erlef/setup-beam@v1
        with:
          otp-version: "29"
          elixir-version: "1.20"
      - run: mix deps.get --check-locked && mix compile
      - name: Fetch the merge commit as data
        run: |
          git fetch --no-tags origin "+refs/pull/$PR/merge:refs/ratchet/merge" "+refs/heads/$BASE:refs/ratchet/base"
          # GitHub updates the merge commit asynchronously. Fail rather than compare an old base.
          test "$(git rev-parse 'refs/ratchet/merge^1')" = "$(git rev-parse refs/ratchet/base)"
      - run: mix plumbline.ratchet --base 'refs/ratchet/merge^1' --head refs/ratchet/merge --pr "$PR"
```

Pin each action to a commit. Do not restore or save caches in this job.
Give it no secrets. Without a merge commit, for example during a conflict,
the job fails.

The ratchet reads `mix.exs`, the Mix configuration, `.plumbline.exs`
and `.doctor.exs` from each side. That runs the pull request's code.
Each side runs in a separate BEAM
without GitHub or Hex tokens. The process that decides the verdict loads
the comparison from the base branch first and reads only JSON from each
side. A configuration written to detect the ratchet and report a different
standard can still mislead it. Review code in `.plumbline.exs` as you
review any other code.

The ratchet fails closed. If it cannot read the base commit or evaluate
either standard, it exits 1.

### Make it binding

The ratchet blocks a merge only when its job is a required status check
in branch protection or a ruleset. Without one, it is a signal: a red
check that anyone can merge past. Require the branch to be up to date, or
use a merge queue, so that the merge commit the ratchet checked is the one
that lands.

Locally, rebase on the base branch first, then compare. Otherwise a change
that reached the base branch after you branched reads as a loosening.

## Check this repository

Plumbline uses the [Jido standard](getting-started.md#use-the-jido-standard).
Its tests need Lean and Lake before Mix compiles Lynx. Install the version
in `lean-toolchain`. The CI and release workflows run `mix plumbline`
and build documentation with warnings treated as errors.
