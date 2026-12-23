defmodule Plumbline.Plugins.GitHub.Settings do
  @moduledoc false

  alias Plumbline.Plugins.GitHub.Document

  @doc "Map a simple observation to one GitHub endpoint."
  @spec path(String.t()) :: String.t() | atom()
  def path("github.actions." <> key) when key in ~w(enabled sha_enforcement),
    do: "/actions/permissions"

  def path("github.actions.untrusted_forks"),
    do: "/actions/permissions/fork-pr-contributor-approval"

  def path("github.actions." <> _), do: "/actions/permissions/workflow"
  def path("github.ci.active"), do: "/actions/workflows/ci.yml"
  def path("github.branch_protected"), do: :branch
  def path("github.release.active"), do: "/actions/workflows/release.yml"
  def path("github.release.published"), do: :latest_release
  def path("github.security.private_reporting"), do: "/private-vulnerability-reporting"
  def path("github.security.dependabot_alerts"), do: "/vulnerability-alerts"
  def path("github.security.actions_scanning"), do: "/code-scanning/default-setup"
  def path("github.security.security_md"), do: :security_md
  def path("github.security.version_updates"), do: :dependabot
  def path("github.access.no_write_keys"), do: "/keys"
  def path("github.access.no_outside_collaborators"), do: "/collaborators?affiliation=outside"
  def path("github.access.no_repo_runners"), do: "/actions/runners"
  def path("github.access.no_hooks"), do: "/hooks"
  def path(_), do: :repo

  @doc "Extract one scalar setting. Missing fields stay unknown."
  @spec value(String.t(), map() | list()) :: term()
  def value("github.delete_branch_on_merge", %{"delete_branch_on_merge" => v}), do: v
  def value("github.allow_squash_merge", %{"allow_squash_merge" => v}), do: v
  def value("github.repo.description", %{"description" => v}), do: present?(v)
  def value("github.repo.license", %{"license" => nil}), do: false

  def value("github.repo.license", %{"license" => %{"spdx_id" => id}}),
    do: present?(id) and id != "NOASSERTION"

  def value("github.repo.issues", %{"has_issues" => v}), do: v

  def value("github.actions.enabled", %{"enabled" => v}), do: v
  def value("github.actions.default_token", %{"default_workflow_permissions" => v}), do: v
  def value("github.actions.pr_approval", %{"can_approve_pull_request_reviews" => v}), do: v

  def value(key, %{"state" => state}) when key in ~w(github.ci.active github.release.active),
    do: state == "active"

  def value("github.branch_protected", %{"protected" => v}), do: v
  def value("github.actions.sha_enforcement", %{"sha_pinning_required" => v}), do: v
  def value("github.actions.untrusted_forks", %{"approval_policy" => v}), do: v

  def value("github.release.published", %{
        "draft" => false,
        "prerelease" => false,
        "published_at" => date
      }),
      do: present?(date)

  def value("github.security.dependabot_alerts", %{"enabled" => v}), do: v
  def value("github.security.security_md", :absent), do: false
  def value("github.security.security_md", text) when is_binary(text), do: present?(text)
  def value("github.security.version_updates", text), do: version_updates(text)
  def value("github.security.actions_scanning", response), do: actions_scanning(response)

  def value("github.security.private_reporting", %{"enabled" => v}), do: v

  def value("github.security." <> field, %{"security_and_analysis" => data}) when is_map(data) do
    name =
      Map.get(
        %{
          "push_protection" => "secret_scanning_push_protection",
          "security_updates" => "dependabot_security_updates"
        },
        field,
        field
      )

    case data[name] do
      %{"status" => state} when state in ~w(enabled disabled) -> state == "enabled"
      _ -> nil
    end
  end

  def value("github.access.no_write_keys", keys) when is_list(keys) do
    cond do
      Enum.any?(keys, &match?(%{"read_only" => false}, &1)) -> false
      Enum.all?(keys, &match?(%{"read_only" => true}, &1)) -> true
      true -> nil
    end
  end

  def value("github.access.no_repo_runners", %{"total_count" => n}) when is_integer(n), do: n == 0

  def value(key, rows)
      when key in ~w(github.access.no_outside_collaborators github.access.no_hooks) and
             is_list(rows),
      do: rows == []

  def value(_, _), do: nil
  defp present?(v), do: is_binary(v) and String.trim(v) != ""

  defp version_updates(:absent), do: false

  defp version_updates(text) when is_binary(text) do
    case Document.read(text) do
      nil ->
        nil

      %{"version" => 2, "updates" => entries} when is_list(entries) ->
        Enum.any?(entries, &scheduled?/1)

      _ ->
        false
    end
  end

  defp version_updates(_), do: nil

  defp scheduled?(
         %{"package-ecosystem" => ecosystem, "schedule" => %{"interval" => interval}} = entry
       )
       when ecosystem in ["mix", "github-actions"] and
              interval in ~w(daily weekly monthly quarterly semiannually yearly cron) do
    Map.get(entry, "open-pull-requests-limit", 5) != 0
  end

  defp scheduled?(_), do: false

  defp actions_scanning(%{"state" => "not-configured"}), do: false

  defp actions_scanning(%{"state" => "configured", "languages" => languages}),
    do: is_list(languages) and "actions" in languages

  defp actions_scanning(_), do: nil
end
