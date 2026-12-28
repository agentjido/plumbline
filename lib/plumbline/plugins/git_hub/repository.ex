defmodule Plumbline.Plugins.GitHub.Repository do
  @moduledoc """
  Read selected repository controls with the GitHub CLI. Use the three
  basic checks by default or select groups with :only. Each API path is
  read once. No account, key, hook or workflow payloads enter the report.
  """
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Runner}
  alias Plumbline.Plugins.GitHub.Snapshot

  @basic ~w(delete_branch_on_merge allow_squash_merge branch_protected)
  @groups [
    repo:
      ~w(delete_branch_on_merge allow_squash_merge repo.identity repo.description repo.license repo.issues repo.hexdocs repo.elixir_topic),
    actions:
      ~w(actions.enabled actions.default_token actions.pr_approval actions.ci_read_only actions.pinned_callers actions.sha_enforcement actions.untrusted_forks),
    ci:
      ~w(ci.active ci.main_run ci.required_checks ci.events ci.failure_gate ci.locked_install ci.standard),
    branch:
      ~w(branch_protected branch.pr_required branch.checks_required branch.owner_review branch.force_push_blocked branch.deletion_blocked),
    release:
      ~w(release.active release.published release.version_match release.pr_compatible release.dry_run_default release.manual_main release.preflight release.protected_publish release.protected_tags),
    security:
      ~w(security.secret_scanning security.push_protection security.security_updates security.private_reporting security.dependabot_alerts security.security_md security.version_updates security.actions_scanning),
    access:
      ~w(access.no_write_keys access.no_outside_collaborators access.no_repo_runners access.no_hooks)
  ]
  @expected %{
    "actions.default_token" => "read",
    "actions.pr_approval" => false,
    "actions.untrusted_forks" => "all_external_contributors",
    "ci.main_run" => "success"
  }

  @impl true
  def check, do: Enum.map(@basic, &setting/1)

  defp setting(key),
    do: Check.new!(:required, "github." <> key, equals: Map.get(@expected, key, true))

  @doc false
  def checks(opts) do
    {only, opts} = Keyword.pop(opts, :only, [:basic])
    options = options!(opts)
    groups = if only == :all, do: Keyword.keys(@groups), else: only

    unless is_list(groups) and groups != [],
      do: raise(ArgumentError, "select GitHub groups with :only")

    for group <- groups, key <- group!(group), uniq: true do
      %{setting(key) | metadata: %{provider: {__MODULE__, options}}}
    end
  end

  defp group!(:basic), do: @basic

  defp group!(group),
    do: @groups[group] || raise(ArgumentError, "unknown GitHub group #{inspect(group)}")

  @impl true
  def recommend(%{status: :unknown, error: :yaml_unavailable}),
    do: "Add the optional :yamerl dependency to read GitHub workflow files."

  def recommend(%{fact: "github.ci.main_run", status: :unknown}),
    do: "Check the completed push run of ci.yml for the current branch head."

  def recommend(%{status: :unknown, evidence: %{source: path}}),
    do: "Check read access and the response from gh api #{path}."

  def recommend(%{fact: "github.branch_protected", evidence: %{source: branch}}),
    do: "Enable branch protection for #{branch}."

  def recommend(%{fact: "github.delete_branch_on_merge", evidence: %{source: repo}}),
    do: "Enable automatic deletion of merged branches for #{repo}."

  def recommend(%{fact: "github.allow_squash_merge", evidence: %{source: repo}}),
    do: "Allow squash merges for #{repo}."

  def recommend(row),
    do: "Review #{row.fact} at #{row.evidence.source}. Expected #{inspect(row.target.equals)}."

  @impl true
  def prompt(row) do
    Plumbline.Prompt.gap(
      row,
      "Inspect the read-only GitHub evidence for #{row.id}. Check missing permissions before drawing conclusions. " <>
        "Report the recommended change without changing GitHub settings. Verify with `#{Enum.join(row.verify, " ")}`."
    )
  end

  @impl true
  def options!(opts) do
    opts =
      Keyword.validate!(opts, [
        :repo,
        :branch,
        :homepage,
        :license,
        :topic,
        required_checks: ["Plumbline standard", "CI gate"],
        app_id: 15_368
      ])

    checks = opts[:required_checks]

    unless match?([_ | _], checks) and Enum.uniq(checks) == checks and Enum.all?(checks, &text?/1),
      do: raise(ArgumentError, "expected unique GitHub required_checks")

    unless is_integer(opts[:app_id]) and opts[:app_id] > 0 and
             Enum.all?(
               Keyword.take(opts, [:branch, :homepage, :license, :topic]),
               &text?(elem(&1, 1))
             ),
           do: raise(ArgumentError, "invalid GitHub branch, homepage or app_id")

    Keyword.put(Keyword.delete(opts, :repo), :github, validate!(opts[:repo]))
  end

  defp text?(value), do: is_binary(value) and String.trim(value) != ""

  defp page?(path) do
    String.ends_with?(path, [
      "/keys",
      "/hooks",
      "?affiliation=outside",
      "/rulesets?includes_parents=true"
    ]) or
      String.contains?(path, "/rules/branches/")
  end

  defp validate!(repo) do
    unless is_binary(repo) and Regex.match?(~r/\A[\w-]+\/[\w-][\w.-]*\z/, repo),
      do: raise(ArgumentError, "expected GitHub owner/repo")

    repo
  end

  @impl true
  def observe(keys, opts) do
    defaults = options!(repo: opts[:github])
    command = Keyword.get(opts, :command, &System.cmd/3)
    read = opts[:reader] || (&get(&1, command))
    Snapshot.observe(keys, Keyword.merge(defaults, opts), read)
  end

  defp get(path, execute) do
    pages = page?(path)
    flags = if pages, do: ["--paginate", "--slurp"], else: []
    command = %Command{executable: "gh", args: ["api", "--method", "GET", path | flags]}

    case Runner.run([{path, command}], nil, execute) do
      [{_, %{exit_code: 0, output: ""}}] ->
        if String.ends_with?(path, "/vulnerability-alerts"),
          do: {:ok, %{"enabled" => true}},
          else: {:error, :invalid_response}

      [{_, %{exit_code: 0, output: json}}] ->
        decode(JSON.decode(json), pages)

      [{_, run}] ->
        if path =~ "/contents/" and run.output =~ "(HTTP 404)",
          do: {:error, :not_found},
          else: {:error, run.error || :read_failed}
    end
  end

  defp decode({:ok, data}, false) when is_map(data), do: {:ok, data}

  defp decode({:ok, pages}, true) when is_list(pages) do
    if Enum.all?(pages, &is_list/1),
      do: {:ok, Enum.concat(pages)},
      else: {:error, :invalid_response}
  end

  defp decode(_, _), do: {:error, :invalid_response}
end
