defmodule Plumbline.GitHubTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Assessment, Check, Project}
  alias Plumbline.Plugins.GitHub.Repository
  alias Plumbline.Plugins.Mix.Compile

  test "one repository read supplies multiple checks and isolates a branch timeout" do
    reader = fn
      "repos/team/app" ->
        send(self(), :repo)

        {:ok,
         %{
           "delete_branch_on_merge" => false,
           "allow_squash_merge" => true,
           "default_branch" => "stable/v1"
         }}

      "repos/team/app/branches/stable%2Fv1" ->
        send(self(), :branch)
        {:error, :timeout}
    end

    result =
      Project.assess(
        plugins: [Compile, Repository],
        github: "team/app",
        reader: reader,
        command: fn "mix", ["compile" | _], _ -> {"", 0} end
      )

    assert_received :repo
    assert_received :branch
    refute_received :repo
    refute_received :branch

    assert [
             %{status: :met, actual: 0},
             %{status: :drift, actual: false},
             %{status: :met, actual: true},
             %{status: :unknown, reason: :collection_error}
           ] = result.results

    assert result.errors == %{"github.branch_protected" => :timeout}
    assert [%{status: :drift}, %{action: :investigate}] = Assessment.climb(result)
  end

  test "selecting one fact skips the branch read and preserves missing data" do
    standard =
      Project.standard!("settings", [
        Check.new!(:required, "github.allow_squash_merge", equals: true)
      ])

    result =
      Project.assess(
        standard: standard,
        github: "team/app",
        reader: fn "repos/team/app" -> {:ok, %{"default_branch" => "main"}} end
      )

    assert result.errors == %{}

    assert [%{status: :unknown, reason: :missing_evidence, evidence: %{source: "repos/team/app"}}] =
             result.results
  end
end
