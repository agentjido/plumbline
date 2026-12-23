# Protect APIs and behavior

Use an API contract to review what callers can use. Use a behavior
contract to check what a call does. Both live in ordinary ExUnit tests.

## Protect a public API

Suppose `Cart` exports `total/1` with the spec below. Write the reviewed
declaration in `test/cart_api_test.exs`.

```elixir
defmodule CartAPITest do
  use Plumbline.APICase, async: true

  public_api Cart do
    @spec total([integer()]) :: integer()
    @deny total: 2
    @deny debug: :all
  end

  test "the empty cart costs nothing" do
    assert Cart.total([]) == 0
  end
end
```

Select `[:plumbline_default, :public_api]` or `[:jido]` in
`.plumbline.exs`. Run `mix plumbline --only public_api`.
Plumbline compiles the project and compares the declarations with its
compiled modules. A public module without a contract produces a separate
finding. Run `mix test test/cart_api_test.exs` to exercise the test bodies.

When a function changes arity, review both the removed export and the new
export. Default arguments can expose several arities. Include every one
that callers can use. Use `@function total: 1` for an export without a spec.
An explicit denial also checks hidden exports. Hiding documentation keeps
a function callable. Make a helper private if callers must never use it.

Use `internal Cart.Storage` for a module with `@moduledoc false`. See the
[declaration rules](getting-started.md#review-the-public-api) for supported
types, callbacks and hidden members.

## Verify behavior

List important requirements separately from the tests. A missing test then
leaves a visible gap. For example, select the following checks.

```elixir
[:plumbline_default, {:behavior, requirements: ["empty cart"]}]
```

Add a named requirement to `test/cart_test.exs`.

```elixir
defmodule CartTest do
  use Plumbline.BehaviorCase, async: true

  requirement "empty cart" do
    assert Cart.total([]) == 0
  end
end
```

Run `mix plumbline --only behavior`. Plumbline uses the shared ExUnit
report to find the matching case and its outcome. Check spelling, filters
and setup if the requirement has no passing case. The test command must
also succeed.

For feature files, match the feature and scenario titles exactly.
The [shared test evidence guide](getting-started.md#share-test-evidence)
shows how to connect Gherkin text, ordinary tags and per-file counts.

## Challenge a proof

To check whether an assertion detects a particular change, define a
[mutation target](getting-started.md#test-a-mutation) and run
`mix plumbline.mutate NAME`. Review survivors against a concrete input.
Use independent controls to find useful comparisons. They cannot give
the original suite credit for a missed change.
