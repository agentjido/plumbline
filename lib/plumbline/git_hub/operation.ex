defmodule Plumbline.GitHub.Operation do
  @moduledoc """
  Translate GitHub settings into repair targets and request data.
  The host supplies decoded observations and owns all transport.
  """

  @token "actions.default_token"
  @approval "actions.pr_approval"
  @alerts "security.dependabot_alerts"
  @scanning "security.secret_scanning"
  @push "security.push_protection"
  @private "security.private_reporting"
  @updates "security.security_updates"
  @forks "actions.untrusted_forks"
  @pin "actions.sha_enforcement"
  @delete "repo.delete_merged"
  @homepage "repo.hexdocs"
  @topic "repo.elixir_topic"
  @codeql "security.actions_scanning"

  @settings [
    {"actions", [{@token, "read"}, {@approval, false}]},
    {"alerts", [{@alerts, true}]},
    {"scanning", [{@scanning, true}]},
    {"push", [{@push, true}]},
    {"reporting", [{@private, true}]},
    {"updates", [{@updates, true}]},
    {"forks", [{@forks, "all_external_contributors"}]},
    {"pinning", [{@pin, true}]},
    {"repository", [{@delete, true}, {@homepage, true}]},
    {"topics", [{@topic, true}]},
    {"codeql", [{@codeql, true}]}
  ]
  @groups for {group, checks} <- @settings, do: {group, Enum.map(checks, &elem(&1, 0))}
  @allowed for {_, checks} <- @settings, check <- checks, into: %{}, do: check
  @scopes ~w(all local_only selected)
  @workflow "/actions/permissions/workflow"
  @vulnerabilities "/vulnerability-alerts"
  @reporting "/private-vulnerability-reporting"
  @contributor "/actions/permissions/fork-pr-contributor-approval"
  @permissions "/actions/permissions"
  @setup "/code-scanning/default-setup"

  @doc "Return the checks that share each operation in execution order."
  @spec groups() :: [{String.t(), [String.t()]}]
  def groups, do: @groups

  @doc "Require the approved direction for a supported check."
  @spec allowed?(String.t(), term()) :: boolean()
  def allowed?(key, target), do: Map.fetch(@allowed, key) === {:ok, target}

  @doc "Read current settings. The reader returns a map, an alerts Boolean or nil."
  @spec read((String.t() -> map() | boolean() | nil), String.t(), map(), String.t()) :: map()
  def read(get, base, _, "actions") do
    data = settings(get.(base <> @workflow))

    %{
      @token => data["default_workflow_permissions"],
      @approval => data["can_approve_pull_request_reviews"]
    }
  end

  def read(get, base, _, "alerts"), do: %{@alerts => get.(base <> @vulnerabilities)}
  def read(_, _, repo, "scanning"), do: %{@scanning => enabled(repo, "secret_scanning")}

  def read(_, _, repo, "push") do
    if enabled(repo, "secret_scanning"),
      do: %{@push => enabled(repo, "secret_scanning_push_protection")},
      else: %{}
  end

  def read(get, base, _, "reporting"),
    do: %{@private => settings(get.(base <> @reporting))["enabled"]}

  def read(get, base, repo, "updates") do
    if get.(base <> @vulnerabilities) == true,
      do: %{@updates => enabled(repo, "dependabot_security_updates")},
      else: %{}
  end

  def read(get, base, _, "forks"),
    do: %{@forks => settings(get.(base <> @contributor))["approval_policy"]}

  def read(get, base, _, "pinning") do
    case get.(base <> @permissions) do
      %{"enabled" => true} = settings ->
        %{@pin => Map.take(settings, ~w(allowed_actions sha_pinning_required))}

      _ ->
        %{}
    end
  end

  def read(_, _, repo, "repository") do
    %{@delete => repo["delete_branch_on_merge"], @homepage => Map.get(repo, "homepage", :unknown)}
  end

  def read(_, _, repo, "topics"), do: %{@topic => sorted(repo["topics"])}

  def read(get, base, _, "codeql") do
    case get.(base <> @setup) do
      %{"state" => "not-configured"} -> %{@codeql => []}
      %{"state" => "configured", "languages" => languages} -> %{@codeql => sorted(languages)}
      _ -> %{}
    end
  end

  defp settings(value) when is_non_struct_map(value), do: value
  defp settings(_), do: %{}

  defp enabled(repo, field) do
    case repo["security_and_analysis"] do
      %{^field => %{"status" => "enabled"}} -> true
      %{^field => %{"status" => "disabled"}} -> false
      _ -> nil
    end
  end

  defp sorted(items) when is_list(items) do
    if Enum.all?(items, &is_binary/1), do: Enum.sort(items)
  end

  defp sorted(_), do: nil

  @doc "Resolve the target from concrete evidence and preserve unrelated settings."
  @spec target!(String.t(), term(), map()) :: term()
  def target!(@homepage, current, %{homepage: url})
      when (is_binary(current) or is_nil(current)) and is_binary(url) do
    unless Regex.match?(~r"\Ahttps://hexdocs\.pm/[a-z][a-z0-9_]*/?\z", url),
      do: raise(ArgumentError, "expected a HexDocs package URL")

    url
  end

  def target!(@topic, topics, %{topic: topic}) when is_list(topics) and is_binary(topic) do
    unless Regex.match?(~r/\A[a-z0-9][a-z0-9-]{0,49}\z/, topic),
      do: raise(ArgumentError, "invalid repository topic")

    Enum.sort(Enum.uniq([topic | topics]))
  end

  def target!(@codeql, languages, _) when is_list(languages),
    do: Enum.sort(Enum.uniq(["actions" | languages]))

  def target!(@pin, %{"sha_pinning_required" => pin, "allowed_actions" => scope}, _)
      when is_boolean(pin) and scope in @scopes,
      do: %{"allowed_actions" => scope, "sha_pinning_required" => true}

  def target!(@token, current, _) when current in ["read", "write"], do: "read"

  def target!(@forks, current, _)
      when current in ~w(first_time_contributors first_time_contributors_new_to_github all_external_contributors),
      do: @allowed[@forks]

  def target!(key, current, _)
      when is_boolean(current) and
             key in [@approval, @alerts, @scanning, @push, @private, @updates, @delete],
      do: @allowed[key]

  def target!(key, _, _),
    do: raise(ArgumentError, "unknown evidence or unmet prerequisite for #{key}")

  @doc "Describe one update from freshly resolved targets. No transport runs here."
  @spec request(String.t(), String.t(), map()) :: {String.t(), String.t(), map()}
  def request(base, "actions", targets),
    do: {"PUT", base <> @workflow, Map.new(targets, &action/1)}

  def request(base, "alerts", %{@alerts => true}), do: {"PUT", base <> @vulnerabilities, %{}}
  def request(base, "scanning", %{@scanning => true}), do: security(base, "secret_scanning")

  def request(base, "push", %{@push => true}),
    do: security(base, "secret_scanning_push_protection")

  def request(base, "reporting", %{@private => true}), do: {"PUT", base <> @reporting, %{}}

  def request(base, "updates", %{@updates => true}),
    do: {"PUT", base <> "/automated-security-fixes", %{}}

  def request(base, "forks", %{@forks => "all_external_contributors"}),
    do: {"PUT", base <> @contributor, %{"approval_policy" => @allowed[@forks]}}

  def request(base, "pinning", %{@pin => settings}),
    do: {"PUT", base <> @permissions, Map.put(target!(@pin, settings, %{}), "enabled", true)}

  def request(base, "repository", targets), do: {"PATCH", base, Map.new(targets, &repository/1)}

  def request(base, "topics", %{@topic => topics}),
    do: {"PUT", base <> "/topics", %{"names" => topics}}

  def request(base, "codeql", %{@codeql => languages}),
    do: {"PATCH", base <> @setup, %{"state" => "configured", "languages" => languages}}

  defp action({@token, "read"}), do: {"default_workflow_permissions", "read"}
  defp action({@approval, false}), do: {"can_approve_pull_request_reviews", false}

  defp repository({@delete, true}), do: {"delete_branch_on_merge", true}
  defp repository({@homepage, url}), do: {"homepage", target!(@homepage, nil, %{homepage: url})}

  defp security(base, field),
    do: {"PATCH", base, %{"security_and_analysis" => %{field => %{"status" => "enabled"}}}}
end
