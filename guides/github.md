# Check a GitHub repository

Use a signed-in GitHub CLI. Add the repository to `.plumbline.exs`.

```elixir
[:plumbline_default, {:github, repo: "owner/project"}]
```

Run `mix plumbline --only github` for three read-only checks. The repository
must allow squash merges, delete merged branches and protect its default
branch. A local standard without `:github` makes no GitHub requests.

## Select more checks

Use `only: :all` for the full profile, or select groups in order.

```elixir
[
  {:github, repo: "owner/project", branch: "main",
   only: [:repo, :ci, :branch, :release],
   required_checks: ["Plumbline standard", "CI gate"], app_id: 15_368}
]
```

| Group | What Plumbline checks |
| --- | --- |
| `:basic` | The three default checks |
| `:repo` | Public repository identity, merge settings, issues, description, license, HexDocs URL and topic |
| `:actions` | Actions access, token permissions, fork approval policy, read-only CI and pinned action references |
| `:ci` | CI workflow state, events, failure gate, locked dependencies, `mix plumbline`, current push and required checks |
| `:branch` | Protection, review and check requirements, workflow ownership, force pushes and deletion |
| `:release` | Published version, workflow state, manual release controls, preflight, publish environment and tag rules |
| `:security` | Secret scanning, push protection, reporting, alerts, Dependabot, Actions scanning and policy file |
| `:access` | Write keys, outside collaborators, repository runners and webhooks |

The example shows the default check names and GitHub App ID. Set
`homepage:`, `license:` or `topic:` to require a specific URL, SPDX ID
or topic. The default URL is `https://hexdocs.pm/project` for this example.
The default topic is `elixir`.

## Read the result

Run `mix plumbline.climb --agent --only github --limit 1`. Plumbline
uses `gh api` with GET. Each selected resource supplies all its facts.
Remote checks run again when you ask for a new result. The report
identifies the source and branch revision when available.

A successful run on a previous commit cannot prove the current branch
passes. Plumbline checks the push run of `ci.yml` and the configured
check names and App ID at the branch head. It reads classic protection
and active branch rules. It reads workflow files at the selected revision.
A release version must be a literal or use a literal `@version` in
`mix.exs`. Plumbline never executes remote source files.

To inspect workflows or Dependabot configuration, add the optional parser
to the consuming project's dependencies and run `mix deps.get`.

```elixir
{:yamerl, "~> 0.10.0", only: [:dev, :test], runtime: false}
```

Missing parser support, access errors and incomplete responses can leave
individual checks `unknown`. Inspect the source and permissions for those
checks. Other valid readings remain available. Plumbline does not change
repository settings.
