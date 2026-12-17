# Getting started

Plumbline runs the quality checks of an Elixir package. It reports the first gap to repair.

## Install

Use Elixir 1.20 or a later 1.x release. Add Plumbline to `deps/0` in `mix.exs`.

```elixir
{:plumbline, "~> 0.7.0", only: [:dev, :test], runtime: false}
```

Get the dependency and compile the project.

```sh
mix deps.get
mix compile
```

## Run the first assessment

Run this command in the project root.

```sh
mix plumbline
```

The command runs all enabled checks. A spinner shows the active check and
elapsed time in an interactive terminal. Each completed row shows the result
for that group. Read the details below the verdict for any failures.
Use `mix plumbline --verbose` for full tool output. Use `mix plumbline.ci`
when a failed check must stop the build.

The five ordered checkpoints are Build, Readable, Tested, Documented and Type checked. A package must meet each checkpoint before it can reach the next one.

If the report says `Enable format`, add `.formatter.exs` in the project root.
Build requires the format check. Use these inputs for a typical Mix project.

```elixir
[inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"]]
```

Run `mix format`, review the changes and run `mix plumbline` again.

Independent checks are outside this order. Examples are `api`, `obligations` and `performance`. An enabled independent check must pass at every checkpoint.

## Read measured and protected

Run `mix plumbline --report` to see the full assessment without repeating the checks.

The `Measured` line shows the last checkpoint that the current checkout meets. The `Protected` line shows the checkpoint in the approved lock `test/plumbline/standard.lock`. Without a lock, `Protected` shows `none` and CI requires all enabled checks.

List the next repairs and enforce the result.

```sh
mix plumbline.climb
mix plumbline.ci
```

`mix plumbline.climb` lists up to five repairs from the last assessment. `mix plumbline.ci` runs the checks and fails on required findings.

## Change a setting

Put overrides in `.plumbline.exs` in the project root. The file returns a keyword list. This example sets the coverage threshold to 95 percent. The default threshold is 90 percent.

```elixir
[coverage: [threshold: 95]]
```

A lower setting cannot reduce a requirement in an approved lock.

## Next step

Read [CI and locks](ci-and-locks.md) to protect the measured checkpoint in CI.
