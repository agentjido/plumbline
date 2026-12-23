defmodule Plumbline.GitHub do
  @moduledoc """
  The 46 checks in the original Keeper repository profile. Supply normalized
  facts from one snapshot. Workflow and release facts in this profile describe
  the conventions of the Plumbline project. Missing facts remain unknown.
  """
  alias Plumbline.Check
  alias Plumbline.GitHub.Operation
  alias Plumbline.Standard

  @groups [
    repo: ~w(identity description license issues delete_merged hexdocs elixir_topic),
    actions:
      ~w(default_token pr_approval ci_read_only pinned_callers sha_enforcement untrusted_forks),
    ci: ~w(failure_gate events main_run locked_install),
    branch: ~w(force_push_blocked deletion_blocked pr_required checks_required owner_review),
    release:
      ~w(pr_compatible dry_run_default manual_main version_match preflight protected_publish protected_tags),
    security:
      ~w(dependabot_alerts secret_scanning push_protection private_reporting security_md security_updates version_updates actions_scanning),
    access: ~w(no_write_keys no_outside_collaborators unapproved_hooks no_repo_runners),
    plumbline: ~w(base_lock measured coverage api_behavior package_rules)
  ]
  @critical ~w(actions.default_token actions.pr_approval ci.failure_gate release.pr_compatible security.dependabot_alerts security.secret_scanning)
  @targets ~w(branch.owner_review actions.untrusted_forks release.protected_publish release.protected_tags security.security_updates)
  @info ~w(repo.delete_merged repo.hexdocs repo.elixir_topic actions.sha_enforcement security.version_updates security.actions_scanning)

  @rules %{
    "access.unapproved_hooks" => [equals: 0],
    "actions.default_token" => [equals: "read"],
    "actions.pr_approval" => [equals: false],
    "actions.untrusted_forks" => [equals: "all_external_contributors"],
    "ci.main_run" => [equals: "success"],
    "plumbline.measured" => [equals: "type_checked"],
    "plumbline.coverage" => [min: 96, unit: "percent"]
  }
  @requires %{
    "branch.checks_required" => ~w(ci.failure_gate release.pr_compatible),
    "branch.pr_required" => ~w(release.pr_compatible),
    "security.push_protection" => ~w(security.secret_scanning),
    "security.security_updates" => ~w(security.dependabot_alerts)
  }

  @default Map.new(@groups, fn {group, _} -> {to_string(group), %{}} end)

  @doc """
  Build all 46 checks or select groups from a decoded Keeper GitHub profile.
  Pass the map under `groups[project]`. The host resolves repository settings.
  Only the measured standard and coverage floor accept overrides.
  """
  @spec standard(String.t(), map()) :: Standard.t()
  def standard(project, groups \\ @default) when is_non_struct_map(groups) do
    unless Map.drop(groups, Map.keys(@default)) == %{},
      do: raise(ArgumentError, "unknown GitHub group")

    checks =
      for {group, names} <- @groups,
          Map.has_key?(groups, to_string(group)),
          rules = rules(group, groups[to_string(group)]),
          name <- names do
        key = "#{group}.#{name}"
        check(key, Map.get(rules, key, equals: true))
      end

    Standard.new!(project, checks)
  end

  defp rules(_, empty) when empty == %{}, do: @rules

  defp rules(:plumbline, overrides) when is_non_struct_map(overrides) do
    Enum.reduce(overrides, @rules, fn
      {"measured", %{"equals" => id} = rule}, rules when map_size(rule) == 1 and is_binary(id) ->
        Map.put(rules, "plumbline.measured", equals: id)

      {"coverage", %{"min" => floor} = rule}, rules
      when map_size(rule) == 1 and is_number(floor) and floor >= 0 and floor <= 100 ->
        Map.put(rules, "plumbline.coverage", min: floor, unit: "percent")

      _, _ ->
        raise ArgumentError, "invalid Plumbline override"
    end)
  end

  defp rules(_, _), do: raise(ArgumentError, "unsupported GitHub override")

  defp check(key, rule) do
    Check.new!(
      key,
      key,
      rule ++
        [
          required: key not in @targets and key not in @info,
          severity: severity(key),
          requires: Map.get(@requires, key, []),
          repairable: Operation.allowed?(key, rule[:equals])
        ]
    )
  end

  defp severity(key) when key in @critical, do: :critical
  defp severity(key) when key in @info, do: :info
  defp severity(_), do: :warning
end
