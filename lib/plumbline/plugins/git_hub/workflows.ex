defmodule Plumbline.Plugins.GitHub.Workflows do
  @moduledoc false
  alias Plumbline.Plugins.GitHub.{BranchRelease, Document}

  @doc "Return scalar evidence, distinguishing absent controls from unavailable input."
  @spec collect(map()) :: %{String.t() => boolean() | nil}
  def collect(%{fetch: fetch, params: params, rulesets: rulesets}) do
    ci = workflow(fetch.(:ci_yaml))
    release = workflow(fetch.(:release_yaml))
    inline = BranchRelease.local?(release)
    shared = if inline, do: %{"jobs" => %{}}, else: workflow(fetch.(:shared_release_yaml))

    %{
      "actions.ci_read_only" => inspect_inputs([ci], &read_only?/1),
      "actions.pinned_callers" => inspect_inputs([ci, release], &pinned?/2),
      "ci.events" => inspect_inputs([ci], &events?(&1, params.branch)),
      "ci.failure_gate" => inspect_inputs([ci], &gate?(&1, params.required_checks)),
      "ci.locked_install" => inspect_inputs([ci], &locked?/1),
      "ci.standard" => inspect_inputs([ci], &standard?/1),
      "release.dry_run_default" => inspect_inputs([release], &dry_run?/1),
      "release.manual_main" => inspect_inputs([release], &manual?(&1, params.branch)),
      "release.pr_compatible" =>
        if(inline,
          do:
            inspect_inputs([release, fetch.(:release_verification)], &BranchRelease.compatible?/2),
          else: inspect_inputs([release, shared], &release_pr?/2)
        ),
      "release.preflight" => inspect_inputs([release], &preflight?/1),
      "release.protected_publish" =>
        inspect_inputs([release, shared, fetch.(:environments)], &protected_publish?/3),
      "release.protected_tags" => inspect_inputs([rulesets], &tags?/1)
    }
  end

  defp inspect_inputs(inputs, check) do
    cond do
      :absent in inputs -> false
      nil in inputs -> nil
      true -> apply(check, inputs)
    end
  rescue
    _ -> nil
  end

  defp workflow(text) when is_binary(text) do
    case Document.read(text) do
      %{"jobs" => jobs} = document when is_map(jobs) and map_size(jobs) > 0 -> document
      _ -> nil
    end
  end

  defp workflow(other), do: other

  defp read_only?(ci) do
    Enum.all?(ci["jobs"], fn {_, job} ->
      read_permission?(Map.get(job, "permissions", ci["permissions"]))
    end)
  end

  defp read_permission?("read-all"), do: true

  defp read_permission?(scopes) when is_map(scopes),
    do: Enum.all?(scopes, fn {_, v} -> v in ["read", "none"] end)

  defp read_permission?(_), do: false

  defp pinned?(ci, release) do
    refs =
      for doc <- [ci, release],
          {_, job} <- doc["jobs"],
          %{"uses" => ref} <- [job | job["steps"] || []],
          not String.starts_with?(ref, "./"),
          do: ref

    refs != [] and Enum.all?(refs, &Regex.match?(~r/@[0-9a-fA-F]{40}\z/, &1))
  end

  defp triggers(doc), do: doc["on"] || doc[true] || %{}

  defp events?(ci, branch) do
    events = triggers(ci)

    Enum.all?(~w(pull_request merge_group push), fn event ->
      Map.has_key?(events, event) and permits_branch?(events[event] || %{}, branch)
    end)
  end

  defp permits_branch?(filters, branch) do
    Map.take(filters, ~w(branches-ignore paths paths-ignore tags)) == %{} and
      branch in (filters["branches"] || [branch])
  end

  # Require a dedicated always-running gate. An always-running summary alone
  # can still succeed when an upstream test fails.
  defp gate?(ci, names) do
    Enum.any?(ci["jobs"], fn {id, job} ->
      needs = List.wrap(job["needs"])

      (job["name"] || id) in names and job["if"] in ["always()", "${{ always() }}"] and
        "ci" in needs and "standard" in needs and
        job["continue-on-error"] in [false, nil] and
        Enum.any?(job["steps"] || [], &failure_step?(&1, needs))
    end)
  end

  defp failure_step?(%{"if" => guard, "run" => run} = step, needs) do
    conditions =
      guard |> String.replace(["${{", "}}"], "") |> String.split("||") |> Enum.map(&String.trim/1)

    expected = Enum.map(needs, &"needs.#{&1}.result != 'success'")

    Enum.sort(conditions) == Enum.sort(expected) and
      String.trim(run) == "exit 1" and step["continue-on-error"] in [false, nil]
  end

  defp failure_step?(_, _), do: false

  defp standard_steps(ci) do
    Enum.filter(ci["jobs"]["standard"]["steps"] || [], fn step ->
      step["if"] == nil and step["continue-on-error"] in [false, nil]
    end)
  end

  defp locked?(ci),
    do:
      Enum.any?(
        standard_steps(ci),
        &(String.trim(&1["run"] || "") == "mix deps.get --check-locked")
      )

  defp standard?(ci),
    do: Enum.any?(standard_steps(ci), &(String.trim(&1["run"] || "") == "mix plumbline"))

  defp commands(text), do: (text || "") |> String.split("&&") |> Enum.map(&String.trim/1)

  defp preflight(release) do
    if BranchRelease.local?(release),
      do: BranchRelease.preflight(release),
      else: commands(release["jobs"]["release"]["with"]["preflight_command"])
  end

  defp manual?(release, branch) do
    job = release["jobs"]["release"]

    Map.keys(triggers(release)) == ["workflow_dispatch"] and
      job["if"] == "github.ref == 'refs/heads/#{branch}'" and
      main_only?(release, job, branch)
  end

  defp main_only?(release, job, branch) do
    if BranchRelease.local?(release),
      do: BranchRelease.guarded?(release),
      else: job["with"]["release_branch"] == branch
  end

  defp dry_run?(release) do
    setting = triggers(release)["workflow_dispatch"]["inputs"]["dry_run"]

    setting["type"] == "boolean" and setting["default"] == true and dry_run_guard?(release)
  end

  defp dry_run_guard?(release) do
    if BranchRelease.local?(release) do
      BranchRelease.guarded?(release)
    else
      Regex.match?(
        ~r/^\$\{\{\s*inputs\.dry_run\s*(?:\|\||\}\})/,
        release["jobs"]["release"]["with"]["dry_run"] || ""
      )
    end
  end

  defp preflight?(release) do
    steps = preflight(release)

    Enum.all?(
      [
        "mix hex.audit",
        "mix plumbline",
        "mix docs --warnings-as-errors",
        "mix hex.publish --dry-run --yes"
      ],
      &(&1 in steps)
    )
  end

  defp release_pr?(release, shared) do
    runs =
      for doc <- [release, shared],
          {_, job} <- doc["jobs"],
          %{"run" => command} <- job["steps"] || [],
          do: command

    Enum.any?(runs, &Regex.match?(~r/^\h*gh pr create\b/m, &1)) and
      not Enum.any?(runs, &Regex.match?(~r/^\h*git push\b.*(?:refs\/heads|TARGET_BRANCH)/m, &1))
  end

  defp protected_publish?(release, shared, %{"environments" => envs}) do
    jobs = for doc <- [release, shared], {_, job} <- doc["jobs"], publish?(job), do: job
    jobs != [] and Enum.all?(jobs, &protected?(&1["environment"], envs))
  end

  defp protected?(%{"name" => name}, envs), do: protected?(name, envs)

  defp protected?(name, envs) when is_binary(name) do
    Enum.any?(envs, fn env ->
      env["name"] == name and
        Enum.any?(env["protection_rules"], fn
          %{"type" => "required_reviewers", "reviewers" => [_ | _]} -> true
          _ -> false
        end)
    end)
  end

  defp protected?(_, _), do: false

  defp publish?(job),
    do:
      Enum.any?(
        job["steps"] || [],
        &Regex.match?(~r/^\h*mix hex\.publish --yes\b/m, &1["run"] || "")
      )

  defp tags?(rulesets) do
    if Enum.all?(rulesets, &is_map/1) do
      rules =
        for %{"target" => "tag", "enforcement" => "active"} = set <- rulesets,
            matches_versions?(set["conditions"]["ref_name"]),
            rule <- set["rules"],
            do: rule["type"]

      "update" in rules and "deletion" in rules
    end
  end

  defp matches_versions?(%{"include" => refs, "exclude" => []}),
    do: Enum.any?(refs, &(&1 in ["~ALL", "refs/tags/v*", "refs/tags/v**"]))

  defp matches_versions?(_), do: false
end
