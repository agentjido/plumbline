# Protect APIs and behavior

An API contract records public declarations. A behavior contract links a
promise to a test.

## Protect a public API

Generate each public module's contract once. Review it and keep it in Git.

```sh
mix plumbline.api.generate MyPackage
mix test test/plumbline
```

The test in `test/plumbline/api/` compares the compiled module with the
reviewed declarations. Additions, removals and changed types fail the check.
Restore the API or request review. Never regenerate tests to pass CI.

## Declare a requirement

Add requirements to `test/plumbline/standard.exs`. Add this path to
`:test_ignore_filters` in `mix.exs` so Mix skips it during test discovery.

```elixir
[
  %Plumbline.Standard.Requirement{
    id: "catalog.lookup.I1",
    boundary: "Catalog.lookup/2",
    must: "Resolve aliases in alias mode.",
    cases: %{"alias" => "Resolve short to vendor/model:stable."}
  }
]
```

Use one tagged test per case in `test/plumbline/behavior/lookup_test.exs`.
Assume the catalog contains the alias `short`.

```elixir
defmodule Catalog.LookupTest do
  use ExUnit.Case
  @moduletag obligation: "catalog.lookup.I1"

  @tag scenario: "alias"
  test "alias lookup returns the canonical ID" do
    assert {:ok, "vendor/model:stable"} = Catalog.lookup("short", match: :alias)
  end
end
```

## Covenant declarations

Plumbline also reads Covenant files that match
`test/contracts/**/*.obligations.md`. Each `###` heading names an obligation
ID. Tune reports the Covenant `scope` as `boundary` and removes enclosing
backticks. Without a scope, the boundary is `null`. The `must` text is the
declared promise and the `expected` value of each proof.

## Three kinds of evidence

Run `mix plumbline --only obligations --agent` for three counts.
`tests` counts executed tests in the selected files. `proofs` counts
passing tests bound to a declared case or Covenant obligation.
`obligations` counts the distinct IDs in scope, including missing required
IDs. An unrelated passing test adds only to `tests`. Check the verdict
and findings before you use these counts.

- **Declarations.** The `obligations` objective checks that each required ID
  has a written declaration with a must statement. It runs no tests.
- **Passing proofs.** The `obligation_tests` objective binds each native case
  to exactly one test. An assertion failure is a violation. Missing,
  duplicate or skipped tests and exceptions leave the case unverified.
- **Defect detection.** Tune checks a trusted runner's report against
  `test/fixtures/defect.json`. A proof detects the defect if it passes on
  clean code and fails at the expected assertion on defective code.

```sh
mix plumbline.tune --agent --only obligations
mix plumbline.tune --agent --only obligation_tests
mix plumbline.tune --agent --only defect_detection --challenge /tmp/challenge.json
```

A passing proof cannot show that the specification is complete. See
[Enforce a standard in CI](ci-and-locks.md) to protect approved contracts.
