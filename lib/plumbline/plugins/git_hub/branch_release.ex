defmodule Plumbline.Plugins.GitHub.BranchRelease do
  @moduledoc false

  @verify "bash .github/scripts/verify-release.sh"
  @push ~S(git push --no-follow-tags origin "HEAD:refs/heads/release/$tag")
  @publish "mix hex.publish --yes"

  @doc "Distinguish local release jobs from a call to a reusable workflow."
  @spec local?(term()) :: boolean()
  def local?(%{"jobs" => %{"release" => %{"steps" => steps}}}), do: is_list(steps)
  def local?(_), do: false

  @doc "Check that both writes require a successful preflight and explicit non-preview dispatch."
  @spec guarded?(map()) :: boolean()
  def guarded?(%{"jobs" => jobs}) do
    Enum.sort(Map.keys(jobs)) == ~w(prepare publish release) and
      get_in(jobs, ~w(release permissions contents)) == "read" and
      Enum.all?(~w(prepare publish), &requires_preflight?(jobs[&1], &1))
  end

  defp requires_preflight?(job, operation) do
    job["needs"] == "release" and job["continue-on-error"] in [nil, false] and
      job["if"] == "inputs.operation == '#{operation}' && !inputs.dry_run && !inputs.hex_dry_run"
  end

  @doc "Return the mandatory preflight commands, excluding skipped or advisory steps."
  @spec preflight(map()) :: [String.t()]
  def preflight(release), do: commands(release["jobs"]["release"])

  @doc "Check the single permitted push and the merged-commit checks before publication."
  @spec compatible?(map(), String.t()) :: boolean()
  def compatible?(%{"jobs" => jobs} = release, script) do
    prepare = commands(jobs["prepare"])
    publish = commands(jobs["publish"])

    guarded?(release) and @push in prepare and
      pushes(jobs) == [@push] and
      Enum.take(Enum.filter(publish, &(&1 in [@verify, @publish])), 2) == [@verify, @publish] and
      merged_version?(script)
  end

  defp commands(job) do
    for step <- job["steps"] || [],
        step["if"] == nil,
        step["continue-on-error"] in [nil, false],
        line <- lines(step),
        do: line
  end

  defp pushes(jobs) do
    for {_, job} <- jobs,
        step <- job["steps"] || [],
        line <- lines(step),
        Regex.match?(~r/\bgit\s+push\b/, line),
        do: line
  end

  defp lines(step), do: (step["run"] || "") |> String.split("\n") |> Enum.map(&String.trim/1)

  defp merged_version?(text) do
    script =
      text
      |> String.split("\n")
      |> Enum.reject(&String.starts_with?(String.trim(&1), "#"))
      |> Enum.join("\n")

    Enum.all?(
      [
        "set -euo pipefail",
        ~S("$repo/commits/$GITHUB_SHA/pulls"),
        ~S(--arg head "release/$TAG_NAME"),
        ~S(.base.ref == "main" and .head.ref == $head and .head.repo.full_name == $repo),
        ~S(.merged_at != null and .merge_commit_sha == $sha),
        "ci.yml/runs?event=push&branch=main&head_sha=$GITHUB_SHA",
        ~S(.head_sha == $sha and .status == "completed" and .conclusion == "success")
      ],
      &String.contains?(script, &1)
    )
  end
end
