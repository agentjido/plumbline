# Generated offline by regenerate_helper.exs with Keeper 8589e5a.
# The repaired snapshot supplies common values. Each profile stores only changes.
defmodule Support.Keeper.ReplayHelper do
  @moduledoc false
  @defaults %{
    reason: nil,
    status: :met,
    unit: nil,
    action: :none,
    target: %{equals: true},
    severity: :warning,
    actual: true,
    intent: :constraint,
    previous: nil,
    confidence: nil,
    gap: nil,
    trend: :unknown
  }
  @checks [
    {"repo.identity", %{}},
    {"repo.description", %{}},
    {"repo.license", %{}},
    {"repo.issues", %{}},
    {"repo.delete_merged", %{severity: :info, intent: :target}},
    {"repo.hexdocs", %{severity: :info, intent: :target}},
    {"repo.elixir_topic", %{severity: :info, intent: :target}},
    {"actions.default_token", %{target: %{equals: "read"}, severity: :critical, actual: "read"}},
    {"actions.pr_approval", %{target: %{equals: false}, severity: :critical, actual: false}},
    {"actions.ci_read_only", %{}},
    {"actions.pinned_callers", %{}},
    {"actions.sha_enforcement", %{severity: :info, intent: :target}},
    {"actions.untrusted_forks",
     %{
       target: %{equals: "all_external_contributors"},
       actual: "all_external_contributors",
       intent: :target
     }},
    {"ci.failure_gate", %{severity: :critical}},
    {"ci.events", %{}},
    {"ci.main_run", %{target: %{equals: "success"}, actual: "success"}},
    {"ci.locked_install", %{}},
    {"branch.force_push_blocked", %{}},
    {"branch.deletion_blocked", %{}},
    {"branch.pr_required", %{}},
    {"branch.checks_required", %{}},
    {"branch.owner_review", %{intent: :target}},
    {"release.pr_compatible", %{severity: :critical}},
    {"release.dry_run_default", %{}},
    {"release.manual_main", %{}},
    {"release.version_match", %{}},
    {"release.preflight", %{}},
    {"release.protected_publish", %{intent: :target}},
    {"release.protected_tags", %{intent: :target}},
    {"security.dependabot_alerts", %{severity: :critical}},
    {"security.secret_scanning", %{severity: :critical}},
    {"security.push_protection", %{}},
    {"security.private_reporting", %{}},
    {"security.security_md", %{}},
    {"security.security_updates", %{intent: :target}},
    {"security.version_updates", %{severity: :info, intent: :target}},
    {"security.actions_scanning", %{severity: :info, intent: :target}},
    {"access.no_write_keys", %{}},
    {"access.no_outside_collaborators", %{}},
    {"access.unapproved_hooks", %{target: %{equals: 0}, actual: 0}},
    {"access.no_repo_runners", %{}},
    {"plumbline.base_lock", %{}},
    {"plumbline.measured", %{target: %{equals: "type_checked"}, actual: "type_checked"}},
    {"plumbline.coverage", %{unit: "percent", target: %{min: 96}, actual: 96.53, gap: 0}},
    {"plumbline.api_behavior", %{}},
    {"plumbline.package_rules", %{}}
  ]
  @cases [
    %{
      name: "before",
      rows: %{
        "actions.sha_enforcement" => %{status: :drift, action: :plan, actual: false},
        "actions.untrusted_forks" => %{
          status: :drift,
          action: :plan,
          actual: "first_time_contributors"
        },
        "branch.checks_required" => %{
          status: :drift,
          action: :blocked,
          actual: false,
          blocked_by: ["plumbline.ci.failure_gate", "plumbline.release.pr_compatible"]
        },
        "branch.deletion_blocked" => %{status: :drift, action: :review, actual: false},
        "branch.force_push_blocked" => %{status: :drift, action: :review, actual: false},
        "branch.owner_review" => %{status: :drift, action: :review, actual: false},
        "branch.pr_required" => %{
          status: :drift,
          action: :blocked,
          actual: false,
          blocked_by: ["plumbline.release.pr_compatible"]
        },
        "ci.failure_gate" => %{status: :drift, action: :review, actual: false},
        "release.pr_compatible" => %{status: :drift, action: :review, actual: false},
        "release.protected_publish" => %{status: :drift, action: :review, actual: false},
        "release.protected_tags" => %{status: :drift, action: :review, actual: false},
        "repo.delete_merged" => %{status: :drift, action: :plan, actual: false},
        "repo.elixir_topic" => %{status: :drift, action: :plan, actual: false},
        "repo.hexdocs" => %{status: :drift, action: :plan, actual: false},
        "security.actions_scanning" => %{status: :drift, action: :plan, actual: false},
        "security.private_reporting" => %{status: :drift, action: :plan, actual: false},
        "security.push_protection" => %{status: :drift, action: :plan, actual: false},
        "security.security_md" => %{status: :drift, action: :review, actual: false},
        "security.security_updates" => %{status: :drift, action: :plan, actual: false},
        "security.version_updates" => %{status: :drift, action: :review, actual: false}
      },
      project: "plumbline",
      ci: :fail,
      climb: [
        "plumbline.ci.failure_gate",
        "plumbline.release.pr_compatible",
        "plumbline.branch.checks_required",
        "plumbline.branch.deletion_blocked",
        "plumbline.branch.force_push_blocked",
        "plumbline.branch.pr_required",
        "plumbline.security.private_reporting",
        "plumbline.security.push_protection",
        "plumbline.security.security_md",
        "plumbline.actions.untrusted_forks",
        "plumbline.branch.owner_review",
        "plumbline.release.protected_publish",
        "plumbline.release.protected_tags",
        "plumbline.security.security_updates",
        "plumbline.actions.sha_enforcement",
        "plumbline.repo.delete_merged",
        "plumbline.repo.elixir_topic",
        "plumbline.repo.hexdocs",
        "plumbline.security.actions_scanning",
        "plumbline.security.version_updates"
      ]
    },
    %{name: "after", rows: %{}, project: "plumbline", ci: :pass, climb: []},
    %{
      name: "jido",
      rows: %{
        "access.no_outside_collaborators" => %{status: :drift, action: :review, actual: false},
        "access.unapproved_hooks" => %{status: :drift, action: :review, actual: 3},
        "actions.default_token" => %{status: :drift, action: :plan, actual: "write"},
        "actions.pinned_callers" => %{status: :drift, action: :review, actual: false},
        "actions.pr_approval" => %{status: :drift, action: :plan, actual: true},
        "actions.sha_enforcement" => %{status: :drift, action: :plan, actual: false},
        "actions.untrusted_forks" => %{
          status: :drift,
          action: :plan,
          actual: "first_time_contributors"
        },
        "branch.checks_required" => %{
          status: :drift,
          action: :blocked,
          actual: false,
          blocked_by: ["jido.ci.failure_gate", "jido.release.pr_compatible"]
        },
        "branch.owner_review" => %{status: :drift, action: :review, actual: false},
        "branch.pr_required" => %{
          status: :drift,
          action: :blocked,
          actual: false,
          blocked_by: ["jido.release.pr_compatible"]
        },
        "ci.events" => %{status: :drift, action: :review, actual: false},
        "ci.failure_gate" => %{status: :drift, action: :review, actual: false},
        "ci.locked_install" => %{status: :drift, action: :review, actual: false},
        "plumbline.api_behavior" => %{
          reason: :missing_evidence,
          status: :unknown,
          action: :blocked,
          actual: nil
        },
        "plumbline.base_lock" => %{status: :drift, action: :review, actual: false},
        "plumbline.coverage" => %{
          reason: :missing_evidence,
          status: :unknown,
          action: :blocked,
          actual: nil,
          gap: nil
        },
        "plumbline.measured" => %{
          reason: :missing_evidence,
          status: :unknown,
          action: :blocked,
          actual: nil
        },
        "plumbline.package_rules" => %{status: :drift, action: :review, actual: false},
        "release.dry_run_default" => %{status: :drift, action: :review, actual: false},
        "release.manual_main" => %{status: :drift, action: :review, actual: false},
        "release.pr_compatible" => %{
          reason: :missing_evidence,
          status: :unknown,
          action: :blocked,
          actual: nil
        },
        "release.preflight" => %{status: :drift, action: :review, actual: false},
        "release.protected_publish" => %{
          reason: :missing_evidence,
          status: :unknown,
          action: :blocked,
          actual: nil
        },
        "release.protected_tags" => %{status: :drift, action: :review, actual: false},
        "release.version_match" => %{status: :drift, action: :review, actual: false},
        "repo.hexdocs" => %{status: :drift, action: :plan, actual: false},
        "security.actions_scanning" => %{status: :drift, action: :plan, actual: false},
        "security.private_reporting" => %{status: :drift, action: :plan, actual: false},
        "security.push_protection" => %{
          status: :drift,
          action: :blocked,
          actual: false,
          blocked_by: ["jido.security.secret_scanning"]
        },
        "security.secret_scanning" => %{status: :drift, action: :plan, actual: false},
        "security.security_md" => %{status: :drift, action: :review, actual: false},
        "security.security_updates" => %{status: :drift, action: :plan, actual: false}
      },
      project: "jido",
      ci: :fail,
      climb: [
        "jido.actions.default_token",
        "jido.actions.pr_approval",
        "jido.ci.failure_gate",
        "jido.release.pr_compatible",
        "jido.security.secret_scanning",
        "jido.access.no_outside_collaborators",
        "jido.access.unapproved_hooks",
        "jido.actions.pinned_callers",
        "jido.branch.checks_required",
        "jido.branch.pr_required",
        "jido.ci.events",
        "jido.ci.locked_install",
        "jido.plumbline.api_behavior",
        "jido.plumbline.base_lock",
        "jido.plumbline.coverage",
        "jido.plumbline.measured",
        "jido.plumbline.package_rules",
        "jido.release.dry_run_default",
        "jido.release.manual_main",
        "jido.release.preflight",
        "jido.release.version_match",
        "jido.security.private_reporting",
        "jido.security.push_protection",
        "jido.security.security_md",
        "jido.actions.untrusted_forks",
        "jido.branch.owner_review",
        "jido.release.protected_publish",
        "jido.release.protected_tags",
        "jido.security.security_updates",
        "jido.actions.sha_enforcement",
        "jido.repo.hexdocs",
        "jido.security.actions_scanning"
      ]
    }
  ]

  def cases do
    for profile <- @cases do
      entries =
        for {key, fields} <- @checks do
          row =
            @defaults
            |> Map.merge(fields)
            |> Map.merge(Map.get(profile.rows, key, %{}))
            |> Map.put(:id, profile.project <> "." <> key)

          {key, row}
        end

      facts = Map.new(entries, fn {key, row} -> {key, row.actual} end)
      Map.put(%{profile | rows: Enum.map(entries, &elem(&1, 1))}, :facts, facts)
    end
  end
end
