defmodule Plumbline.GitHub.OperationTest do
  use ExUnit.Case, async: true

  alias Plumbline.GitHub.Operation

  @base "repos/org/demo"
  @actions @base <> "/actions/permissions"
  @workflow @actions <> "/workflow"
  @forks @actions <> "/fork-pr-contributor-approval"
  @alerts @base <> "/vulnerability-alerts"
  @report @base <> "/private-vulnerability-reporting"
  @scan @base <> "/code-scanning/default-setup"
  @profile %{homepage: "https://hexdocs.pm/demo", topic: "elixir"}
  @repo %{
    "homepage" => nil,
    "topics" => ["testing", "beam"],
    "delete_branch_on_merge" => false,
    "security_and_analysis" => %{
      "secret_scanning" => %{"status" => "enabled"},
      "secret_scanning_push_protection" => %{"status" => "disabled"},
      "dependabot_security_updates" => %{"status" => "disabled"}
    }
  }

  defp read(@workflow),
    do: %{"default_workflow_permissions" => "write", "can_approve_pull_request_reviews" => true}

  defp read(@alerts), do: true
  defp read(@report), do: %{"enabled" => false}
  defp read(@forks), do: %{"approval_policy" => "first_time_contributors"}
  defp read(@scan), do: %{"state" => "configured", "languages" => ["ruby"]}

  defp read(@actions),
    do: %{"enabled" => true, "allowed_actions" => "selected", "sha_pinning_required" => false}

  defp before("alerts"), do: Operation.read(fn @alerts -> false end, @base, @repo, "alerts")

  defp before("scanning") do
    repo = put_in(@repo, ["security_and_analysis", "secret_scanning", "status"], "disabled")
    Operation.read(&read/1, @base, repo, "scanning")
  end

  defp before(group), do: Operation.read(&read/1, @base, @repo, group)

  test "13 settings produce 11 exact requests and preserve the other settings" do
    requests =
      for {group, keys} <- Operation.groups() do
        observed = before(group)
        assert Enum.sort(Map.keys(observed)) == Enum.sort(keys)

        targets =
          Map.new(observed, fn {key, value} ->
            target = Operation.target!(key, value, @profile)
            refute target == value
            assert Operation.target!(key, target, @profile) == target
            {key, target}
          end)

        Operation.request(@base, group, targets)
      end

    assert requests == [
             {"PUT", @workflow,
              %{
                "default_workflow_permissions" => "read",
                "can_approve_pull_request_reviews" => false
              }},
             {"PUT", @alerts, %{}},
             {"PATCH", @base, enabled("secret_scanning")},
             {"PATCH", @base, enabled("secret_scanning_push_protection")},
             {"PUT", @report, %{}},
             {"PUT", @base <> "/automated-security-fixes", %{}},
             {"PUT", @forks, %{"approval_policy" => "all_external_contributors"}},
             {"PUT", @actions, %{read(@actions) | "sha_pinning_required" => true}},
             {"PATCH", @base,
              %{"delete_branch_on_merge" => true, "homepage" => @profile.homepage}},
             {"PUT", @base <> "/topics", %{"names" => ["beam", "elixir", "testing"]}},
             {"PATCH", @scan, %{"state" => "configured", "languages" => ["actions", "ruby"]}}
           ]
  end

  defp enabled(field), do: %{"security_and_analysis" => %{field => %{"status" => "enabled"}}}

  test "a selected field does not expand to the whole operation group" do
    assert Operation.request(@base, "actions", %{"actions.pr_approval" => false}) ==
             {"PUT", @workflow, %{"can_approve_pull_request_reviews" => false}}

    assert Operation.request(@base, "repository", %{"repo.delete_merged" => true}) ==
             {"PATCH", @base, %{"delete_branch_on_merge" => true}}
  end

  test "allow only the designated direction for each of the 13 settings" do
    special = %{
      "actions.default_token" => "read",
      "actions.pr_approval" => false,
      "actions.untrusted_forks" => "all_external_contributors"
    }

    keys = Enum.flat_map(Operation.groups(), &elem(&1, 1))
    assert length(Enum.uniq(keys)) == 13
    refute Operation.allowed?("unsupported", true)

    for key <- keys do
      target = Map.get(special, key, true)
      assert Operation.allowed?(key, target)
      refute Operation.allowed?(key, target != true)
    end
  end

  test "missing values and unmet prerequisites cannot supply repair targets" do
    for {group, keys} <- Operation.groups() do
      missing = Operation.read(fn _ -> nil end, @base, %{}, group)

      for key <- keys do
        assert_raise ArgumentError, fn -> Operation.target!(key, missing[key], @profile) end
      end
    end

    assert Operation.read(fn @alerts -> false end, @base, @repo, "updates") == %{}

    assert Operation.read(fn @actions -> %{"enabled" => false} end, @base, @repo, "pinning") ==
             %{}

    assert Operation.read(&read/1, @base, %{"topics" => [false]}, "topics")["repo.elixir_topic"] ==
             nil
  end

  test "an absent setup enables only Actions and bad profile settings fail" do
    get = fn @scan -> %{"state" => "not-configured", "languages" => ["ruby"]} end
    key = "security.actions_scanning"
    observed = Operation.read(get, @base, @repo, "codeql")
    assert Operation.target!(key, observed[key], @profile) == ["actions"]

    assert_raise ArgumentError, fn ->
      Operation.target!("repo.hexdocs", nil, %{homepage: "https://example.org/demo"})
    end

    assert_raise ArgumentError, fn ->
      Operation.target!("repo.elixir_topic", [], %{topic: "--bad"})
    end
  end
end
