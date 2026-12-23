defmodule Plumbline.GitHub.RepairTest do
  use ExUnit.Case, async: true

  alias Plumbline.GitHub
  alias Plumbline.GitHub.{Operation, Repair}

  @profile %{repository: "org/demo", homepage: "https://hexdocs.pm/demo", topic: "elixir"}
  @base "repos/org/demo"
  @permissions @base <> "/actions/permissions"
  @workflow @permissions <> "/workflow"
  @reporting @base <> "/private-vulnerability-reporting"
  @alerts @base <> "/vulnerability-alerts"
  @updates @base <> "/automated-security-fixes"
  @topics @base <> "/topics"
  @first ~w(actions.default_token actions.pr_approval security.dependabot_alerts security.secret_scanning)
  @second ~w(security.push_protection security.private_reporting security.security_updates
             actions.untrusted_forks actions.sha_enforcement repo.delete_merged repo.hexdocs
             repo.elixir_topic security.actions_scanning)

  test "repair 13 settings in two passes and verify all 11 writes before continuing" do
    Process.put(@base, %{
      "full_name" => @profile.repository,
      "id" => 42,
      "visibility" => "public",
      "archived" => false,
      "disabled" => false,
      "permissions" => %{"admin" => true},
      "delete_branch_on_merge" => false,
      "homepage" => nil,
      "topics" => ["testing"],
      "security_and_analysis" => %{
        "secret_scanning" => %{"status" => "disabled"},
        "secret_scanning_push_protection" => %{"status" => "disabled"},
        "dependabot_security_updates" => %{"status" => "disabled"}
      }
    })

    Process.put(@alerts, false)
    Process.put(@reporting, %{"enabled" => false})
    Process.put(@base <> "/code-scanning/default-setup", %{"state" => "not-configured"})

    Process.put(@permissions <> "/fork-pr-contributor-approval", %{
      "approval_policy" => "first_time_contributors"
    })

    Process.put(@workflow, %{
      "default_workflow_permissions" => "write",
      "can_approve_pull_request_reviews" => true
    })

    Process.put(@permissions, %{
      "enabled" => true,
      "allowed_actions" => "selected",
      "sha_pinning_required" => false
    })

    facts = Map.new(@first ++ @second, &{&1, false})

    initial =
      Map.merge(facts, %{
        "actions.default_token" => "write",
        "actions.pr_approval" => true,
        "actions.untrusted_forks" => "first_time_contributors"
      })

    standard = GitHub.standard("demo")
    apply_pass(Plumbline.assess(standard, initial), @first, ~w(actions alerts scanning))

    next =
      Map.merge(initial, %{
        "actions.default_token" => get(@workflow)["default_workflow_permissions"],
        "actions.pr_approval" => get(@workflow)["can_approve_pull_request_reviews"],
        "security.secret_scanning" =>
          get(@base)["security_and_analysis"]["secret_scanning"]["status"] == "enabled",
        "security.dependabot_alerts" => get(@alerts)
      })

    apply_pass(
      Plumbline.assess(standard, next),
      @second,
      ~w(push reporting updates forks pinning repository topics codeql)
    )

    assert get(@base)["topics"] == ["elixir", "testing"]
    assert get(@permissions)["allowed_actions"] == "selected"
  end

  defp apply_pass(assessment, keys, groups) do
    ids = Enum.map(keys, &("demo." <> &1))
    opts = [allow: ids, get: &get/1, write: &write/1]
    plan = Repair.plan!(assessment, @profile, ids, &get/1)
    assert plan.subject == {@profile.repository, 42}
    assert Enum.map(plan.operations, & &1.kind) == groups
    changed = Enum.flat_map(plan.operations, &Map.keys(&1.after))
    assert Enum.sort(changed) == Enum.sort(keys)
    refute_received :write

    assert {:ok, verified} = Repair.run(assessment, @profile, plan, opts)
    assert length(verified) == length(groups)
    assert Process.get(:pending) == nil
    for _ <- groups, do: assert_received(:write)

    for operation <- plan.operations do
      current = Operation.read(&get/1, @base, get(@base), operation.kind)
      assert current == operation.after
    end

    empty = Repair.plan!(assessment, @profile, ids, &get/1)
    assert empty.operations == []
    assert Repair.run(assessment, @profile, empty, opts) == {:ok, []}
    refute_received :write
  end

  defp get(path) do
    if Process.get(:pending) == path, do: Process.delete(:pending)
    Process.get(path)
  end

  defp write({_, path, body}) do
    assert Process.get(:pending) == nil
    {key, value} = response(path, body)
    Process.put(key, value)
    Process.put(:pending, key)
    send(self(), :write)
    :ok
  end

  defp response(@alerts, _), do: {@alerts, true}

  defp response(@updates, _),
    do: security(%{"dependabot_security_updates" => %{"status" => "enabled"}})

  defp response(@topics, body), do: {@base, Map.put(get(@base), "topics", body["names"])}
  defp response(@base, %{"security_and_analysis" => changes}), do: security(changes)
  defp response(@base, body), do: {@base, Map.merge(get(@base), body)}
  defp response(@reporting, _), do: {@reporting, %{"enabled" => true}}
  defp response(path, body), do: {path, body}

  defp security(changes) do
    {@base, Map.update!(get(@base), "security_and_analysis", &Map.merge(&1, changes))}
  end
end
