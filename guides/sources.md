# Collect facts with plugins

Use a command plugin for one process and an observer for a read that
supplies several facts. The project runs the selected checks in order.
The evaluator can also assess facts you supply directly.

## Combine readings

In a Mix project, put the following list in `.plumbline.exs`. Replace the
example URL and repository before you run it. Both reads are explicit.

```elixir
[
  :plumbline_default,
  {:http, name: :health, url: "https://example.org/health",
   status: 200, latency_ms: 500, json: [{"ready", true}]},
  {:github, repo: "owner/project"}
]
```

Run `mix plumbline --only http` to read the endpoint. A single request
supplies the status, latency and JSON value. If the body is invalid JSON,
the response status and latency remain available. See the
[HTTP options](getting-started.md#read-remote-evidence) for limits.

Run `mix plumbline --only github` to check the repository. The
[GitHub plugin](github.md) reads each selected resource once through the
GitHub CLI. If a branch read fails, repository facts can still pass.

## Read local evidence

The test check shares structured ExUnit results with coverage, test
suites, behavior contracts and lesson checks. Use
`mix plumbline.climb --agent --limit 1` to see the first action and
inspect the corresponding check in `checks`.

Mutation checks read [saved results](getting-started.md#test-a-mutation).
After changing a target or its inputs, run `mix plumbline.mutate NAME`
to collect new evidence. A fresh assessment alone does not run mutants.

## Supply your own facts

Use `Plumbline.Project.assess/1` to collect and assess project evidence.
For an in-memory evaluation, pass a standard and a facts map to
`Plumbline.assess/2`. Use the third argument for errors and evidence.
The [snapshot example](overview.md#assess-a-github-snapshot) needs no
external service.
