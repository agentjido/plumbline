defmodule Plumbline.Plugins.GitHubTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Assessment, Config, Project}
  alias Plumbline.Plugins.GitHub.{Document, Repository}

  @sha String.duplicate("a", 40)
  @repo "repos/owner/demo"
  @branch "/branches/main"
  @rule "/rules/branches/main"
  @classic @branch <> "/protection"
  @run "/actions/workflows/ci.yml/runs?branch=main&event=push&head_sha=#{@sha}&per_page=1"
  @check_runs "/commits/#{@sha}/check-runs?app_id=15368&filter=latest&per_page=100"
  @success %{
    "conclusion" => "success",
    "status" => "completed",
    "head_sha" => @sha,
    "head_branch" => "main",
    "path" => ".github/workflows/ci.yml",
    "event" => "push"
  }
  @settings %{
    "default_branch" => "main",
    "visibility" => "public",
    "archived" => false,
    "disabled" => false,
    "full_name" => "owner/demo",
    "topics" => ["elixir"],
    "license" => %{"spdx_id" => "Apache-2.0"},
    "has_issues" => true,
    "description" => "App",
    "homepage" => "https://hexdocs.pm/demo",
    "allow_squash_merge" => true,
    "delete_branch_on_merge" => true,
    "security_and_analysis" => %{
      "dependabot_security_updates" => %{"status" => "enabled"},
      "secret_scanning" => %{"status" => "enabled"},
      "secret_scanning_push_protection" => %{"status" => "enabled"}
    }
  }

  defp responses do
    files =
      for file <-
            ~w(.github/workflows/ci.yml .github/workflows/release.yml .github/scripts/verify-release.sh mix.exs .github/CODEOWNERS),
          into: %{},
          do: {path(file), content(File.read!(file))}

    checks =
      for name <- ["CI gate", "Plumbline standard"],
          do: Map.merge(@success, %{"name" => name, "app" => %{"id" => 15_368}})

    security = """
    version: 2
    updates:
      - package-ecosystem: mix
        schedule:
          interval: weekly
    """

    Map.merge(files, %{
      "" => @settings,
      @branch => %{"name" => "main", "protected" => true, "commit" => %{"sha" => @sha}},
      @classic => %{
        "required_status_checks" => %{"checks" => [%{"context" => "CI gate", "app_id" => 15_368}]},
        "allow_force_pushes" => %{"enabled" => false},
        "allow_deletions" => %{"enabled" => false}
      },
      @rule => [
        %{"type" => "pull_request", "parameters" => %{"require_code_owner_review" => true}},
        %{
          "type" => "required_status_checks",
          "parameters" => %{
            "required_status_checks" => [
              %{"context" => "Plumbline standard", "integration_id" => 15_368}
            ]
          }
        }
      ],
      @run => %{"workflow_runs" => [@success]},
      @check_runs => %{"check_runs" => checks},
      "/releases/latest" => %{
        "published_at" => "2026",
        "draft" => false,
        "prerelease" => false,
        "tag_name" => "v" <> Mix.Project.config()[:version]
      },
      "/actions/permissions" => %{"enabled" => true, "sha_pinning_required" => true},
      "/actions/permissions/workflow" => %{
        "default_workflow_permissions" => "read",
        "can_approve_pull_request_reviews" => false
      },
      "/actions/permissions/fork-pr-contributor-approval" => %{
        "approval_policy" => "all_external_contributors"
      },
      "/actions/workflows/ci.yml" => %{"state" => "active"},
      "/actions/workflows/release.yml" => %{"state" => "active"},
      "/vulnerability-alerts" => %{"enabled" => true},
      "/private-vulnerability-reporting" => %{"enabled" => true},
      "/code-scanning/default-setup" => %{"state" => "configured", "languages" => ["actions"]},
      "/keys" => [%{"read_only" => true}],
      "/collaborators?affiliation=outside" => [],
      "/hooks" => [],
      "/actions/runners" => %{"total_count" => 0},
      "/rulesets?includes_parents=true" => [
        %{"target" => "tag", "enforcement" => "active", "id" => 7}
      ],
      "/rulesets/7" => %{
        "id" => 7,
        "target" => "tag",
        "enforcement" => "active",
        "conditions" => %{"ref_name" => %{"include" => ["refs/tags/v*"], "exclude" => []}},
        "rules" => [%{"type" => "update"}, %{"type" => "deletion"}]
      },
      "/environments" => %{
        "environments" => [
          %{
            "name" => "hex",
            "protection_rules" => [
              %{"type" => "required_reviewers", "reviewers" => [%{"id" => 1}]}
            ]
          }
        ]
      },
      path(".github/SECURITY.md") => {:error, :not_found},
      path("SECURITY.md") => content("Private policy text"),
      path(".github/dependabot.yml") => content(security)
    })
  end

  defp content(text), do: %{"encoding" => "base64", "content" => Base.encode64(text)}
  defp path(file), do: "/contents/#{file}?ref=#{@sha}"

  defp assess(responses, selector \\ nil, opts \\ []) do
    standard = Config.standard!("project", github: [repo: "owner/demo", only: :all] ++ opts)
    standard = if selector, do: Config.focus!(standard, selector), else: standard

    Project.assess(
      standard: standard,
      reader: fn @repo <> path ->
        send(self(), {:read, path})

        case Map.fetch!(responses, path) do
          {:error, _} = error -> error
          data -> {:ok, data}
        end
      end
    )
  end

  test "the checked-in workflows and one response per endpoint supply the whole profile" do
    reads = responses()
    result = assess(reads)

    failures =
      for row <- result.results, row.status != :met, do: {row.fact, row.status, row.error}

    assert failures == []

    for path <- Map.keys(reads) do
      assert_received {:read, ^path}
      refute_received {:read, ^path}
    end

    refute inspect(result) =~ "Private policy text"
    assert Assessment.passed?(result)
  end

  test "an unrelated, obsolete or incomplete workflow cannot establish current success" do
    for patch <- [
          %{"head_sha" => "old"},
          %{"head_branch" => "feature"},
          %{"event" => "pull_request"},
          %{"path" => ".github/workflows/other.yml"},
          %{"status" => "in_progress"}
        ] do
      reads = put_in(responses(), [@run, "workflow_runs"], [Map.merge(@success, patch)])
      assert [%{status: :unknown}] = assess(reads, "ci.main_run").results
    end

    reads =
      put_in(responses(), [@run, "workflow_runs"], [%{@success | "conclusion" => "failure"}])

    assert [%{status: :drift}] = assess(reads, "ci.main_run").results

    assert [%{status: :unknown}] =
             assess(Map.put(reads, @branch, {:error, :timeout}), "ci.main_run").results

    assert [%{status: :unknown}] =
             assess(put_in(reads, [@check_runs, "check_runs"], []), "ci.required_checks").results
  end

  test "classic and modern rules can combine, with exact app, check and effective ownership" do
    reads = responses()
    assert [%{status: :met}] = assess(reads, "branch.checks_required").results

    for patch <- [%{"context" => "Other"}, %{"app_id" => 123}] do
      wrong =
        update_in(
          reads,
          [@classic, "required_status_checks", "checks", Access.at(0)],
          &Map.merge(&1, patch)
        )

      assert [%{status: :drift}] = assess(wrong, "branch.checks_required").results
    end

    assert [%{status: :met}] =
             assess(%{reads | @rule => []}, "branch.checks_required",
               required_checks: ["CI gate"]
             ).results

    assert [%{status: :unknown}] =
             assess(%{reads | @classic => {:error, :timeout}}, "branch.checks_required").results

    no_owner =
      Map.put(
        reads,
        path(".github/CODEOWNERS"),
        content("* @maintainers\n/.github/workflows/ci.yml\n")
      )

    assert [%{status: :drift}] = assess(no_owner, "branch.owner_review").results

    unprotected = %{
      reads
      | @rule => [],
        @classic => {:error, :not_found},
        @branch => %{"protected" => false}
    }

    assert [%{status: :drift}] = assess(unprotected, "branch.pr_required").results
  end

  test "inspect the remote project version as data and never substitute the local version" do
    reads = responses()
    key = path("mix.exs")

    other =
      content(
        "defmodule Remote do\n @version \"88.1.0\"\n def project, do: [version: @version]\nend"
      )

    assert [%{status: :drift}] =
             assess(Map.put(reads, key, other), "release.version_match").results

    for bad <- [
          content("raise :do_not_eval"),
          content("def project, do: [version: calc()]"),
          %{"encoding" => "base64", "content" => "%"},
          {:error, :timeout}
        ] do
      assert [%{status: :unknown}] =
               assess(Map.put(reads, key, bad), "release.version_match").results
    end
  end

  test "invalid settings, unsafe or incomplete YAML and weak workflow steps fail closed" do
    assert Document.available?()

    for yaml <- [
          "a: &a [x]\nb: *a",
          "not: [",
          "---\na: 1\n---\nb: 2",
          String.duplicate("x", 1_048_577)
        ] do
      assert Document.read(yaml) == nil
    end

    for opts <- [[app_id: 0], [required_checks: []], [required_checks: ["x", "x"]], [branch: ""]] do
      assert_raise ArgumentError, fn -> Config.standard!("p", github: [repo: "a/b"] ++ opts) end
    end

    reads = responses()

    for {key, file, old, new} <- [
          {"ci.failure_gate", "ci.yml", "exit 1", "exit 0"},
          {"ci.failure_gate", "ci.yml", " || needs.consumer.result != 'success'", ""},
          {"ci.locked_install", "ci.yml", "--check-locked", ""},
          {"ci.standard", "ci.yml", "mix plumbline", "mix test"},
          {"ci.events", "ci.yml", "merge_group:", "other:"},
          {"actions.ci_read_only", "ci.yml", "contents: read", "contents: write"},
          {"actions.pinned_callers", "ci.yml", "3d3c42e5aac5ba805825da76410c181273ba90b1",
           "main"},
          {"release.preflight", "release.yml", "mix hex.audit", "echo hello"},
          {"release.dry_run_default", "release.yml", "default: true", "default: false"},
          {"release.protected_publish", "release.yml", "environment: hex", "environment: unsafe"}
        ] do
      file = ".github/workflows/" <> file
      changed = content(String.replace(File.read!(file), old, new))
      assert [%{status: :drift}] = assess(Map.put(reads, path(file), changed), key).results
    end
  end

  test "gh falls back on missing policy files only and keeps access errors unknown" do
    standard =
      Config.standard!("project", github: [repo: "owner/demo", only: [:security]])
      |> Config.focus!("security.security_md")

    reads = responses()
    first = path(".github/SECURITY.md")
    second = path("SECURITY.md")

    for {status, expected} <- [{404, :met}, {403, :unknown}] do
      command = fn "gh", ["api", "--method", "GET", @repo <> suffix], _ ->
        send(self(), {:api, suffix})

        if suffix == first,
          do: {"gh: unavailable (HTTP #{status})", 1},
          else: {JSON.encode!(Map.fetch!(reads, suffix)), 0}
      end

      assert [%{status: ^expected}] = Project.assess(standard: standard, command: command).results
      assert_received {:api, ^first}

      if status == 404,
        do: assert_received({:api, ^second}),
        else: refute_received({:api, ^second})
    end
  end

  test "follow a pinned release workflow and check the actual publishing job" do
    caller = """
    on:
      workflow_dispatch:
        inputs:
          dry_run: {type: boolean, default: true}
    jobs:
      release:
        if: github.ref == 'refs/heads/main'
        uses: owner/demo/.github/workflows/shared.yml@#{@sha}
        with:
          release_branch: main
          dry_run: ${{ inputs.dry_run }}
          preflight_command: mix hex.audit && mix plumbline && mix docs --warnings-as-errors && mix hex.publish --dry-run --yes
    """

    publish = """
    jobs:
      publish:
        environment: {name: hex}
        steps:
          - run: gh pr create
          - run: mix hex.publish --yes
    """

    shared = path(".github/workflows/shared.yml")
    reads = Map.put(responses(), path(".github/workflows/release.yml"), content(caller))
    assert Assessment.met?(assess(Map.put(reads, shared, content(publish))))
    assert_received {:read, ^shared}
    unsafe = String.replace(publish, "gh pr create", "git push origin TARGET_BRANCH")

    result =
      assess(Map.put(reads, shared, content(String.replace(unsafe, "name: hex", "name: dev"))))

    assert Enum.sort(for row <- result.results, row.status == :drift, do: row.fact) ==
             ~w(github.release.pr_compatible github.release.protected_publish)
  end

  test "a missing policy is drift, an unreadable policy or missing head is unknown" do
    missing =
      for file <-
            ~w(SECURITY.md docs/SECURITY.md .github/dependabot.yml .github/dependabot.yaml .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS .github/workflows/ci.yml),
          into: %{},
          do: {path(file), {:error, :not_found}}

    reads = Map.merge(responses(), missing)
    facts = Map.new(assess(reads).results, &{&1.fact, &1.status})

    for name <- ~w(security.security_md security.version_updates ci.standard branch.owner_review) do
      assert facts["github." <> name] == :drift
    end

    for {text, expected} <- [
          {"[", :unknown},
          {"version: 1", :drift},
          {"version: 2\nupdates: [{}]", :drift}
        ] do
      result =
        assess(
          Map.put(reads, path(".github/dependabot.yml"), content(text)),
          "security.version_updates"
        )

      assert [%{status: ^expected}] = result.results
    end

    assert [%{status: :unknown} = row] =
             assess(Map.put(reads, @branch, %{}), "ci.main_run").results

    assert Repository.recommend(row) =~ "branch head"
  end

  test "gh reads every key page and distinguishes an empty 204 from malformed JSON" do
    standard =
      Config.standard!("project", github: [repo: "owner/demo", only: [:access, :security]])

    for {body, expected} <- [
          {"[[],[{\"read_only\":false}]]", :drift},
          {"[{}]", :unknown},
          {"oops", :unknown},
          {"[[{}]]", :unknown},
          {"[[]]", :met}
        ] do
      command = fn "gh",
                   ["api", "--method", "GET", @repo <> "/keys", "--paginate", "--slurp"],
                   _ ->
        {body, 0}
      end

      result =
        Project.assess(
          standard: Config.focus!(standard, "access.no_write_keys"),
          command: command
        )

      assert [%{status: ^expected}] = result.results
    end

    command = fn "gh", ["api", "--method", "GET", @repo <> "/vulnerability-alerts"], _ ->
      {"", 0}
    end

    assert Assessment.met?(
             Project.assess(
               standard: Config.focus!(standard, "security.dependabot_alerts"),
               command: command
             )
           )
  end

  test "recommend specific repairs for disabled settings" do
    assert_raise ArgumentError, fn -> Repository.checks(repo: "bad") end
    assert_raise ArgumentError, fn -> Repository.checks(repo: "owner/demo", only: []) end
    assert Repository.recommend(%{status: :unknown, error: :yaml_unavailable}) =~ ":yamerl"

    reads =
      responses()
      |> put_in(["", "license"], nil)
      |> put_in(["", "delete_branch_on_merge"], false)
      |> put_in(["", "allow_squash_merge"], false)
      |> put_in([@branch, "protected"], false)
      |> put_in(["/code-scanning/default-setup", "state"], "not-configured")

    steps =
      for row <- assess(reads).results,
          row.status == :drift,
          into: %{},
          do: {row.fact, Repository.recommend(row)}

    assert steps["github.branch_protected"] =~ "branch protection"
    assert steps["github.delete_branch_on_merge"] =~ "automatic deletion"
    assert steps["github.allow_squash_merge"] =~ "squash merges"
    assert steps["github.repo.license"] =~ "license"
    assert steps["github.security.actions_scanning"] =~ "actions_scanning"
  end
end
