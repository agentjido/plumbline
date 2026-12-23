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
| Only goals are unmet or unknown | 0 |
| A required check has unresolved drift | 1 |
| A required check lacks evidence | 1 |

An active exception can excuse known drift. It cannot excuse missing
evidence. The summary counts every check, including goals. Use the verdict
to decide whether the job passes.

## Read the result

`mix plumbline --agent` writes one JSON report with the same exit status.
Compile the project before capturing stdout so Mix build messages stay
outside the report. To preserve the report on failure, redirect stdout.

```sh
mix compile --warnings-as-errors
mix plumbline --agent > plumbline.json
```

`mix plumbline.climb --agent --limit 1` lists the first available repair
and keeps all measurements. It reuses a matching local assessment or runs
the checks again. Use `--fresh` to force another run. GitHub observations
and custom providers always require a new assessment. A completed climb
exits 0 even if the report has `"passed": false`.

Use `mix plumbline --only credo` for [focused verification](getting-started.md#verify-a-repair).
The exit status covers the selection and its prerequisites. CI uses the
full command to enforce all requirements.

## Check this repository

Plumbline uses the [Jido standard](getting-started.md#use-the-jido-standard).
Its tests need Lean and Lake before Mix compiles Lynx. Install the version
in `lean-toolchain`. The CI and release workflows run `mix plumbline`
and build documentation with warnings treated as errors.
