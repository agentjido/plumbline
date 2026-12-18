defmodule Plumbline.Behavior.Boundaries do
  @moduledoc """
  Keep negative guarantees and strategic exclusions visible. An exclusion
  can constrain a dependency declaration. That narrow check cannot certify
  the absence of an entire capability.
  """

  @scope "Direct dependencies returned by mix.exs in this Mix environment, including optional and environment-limited entries."
  @limits "Does not inspect transitive dependencies, runtime calls or the capability itself."

  @doc "Identify violations in the current Mix configuration, independently of installed packages."
  @spec conflicts([Plumbline.Standard.Exclusion.t()]) :: [String.t()]
  def conflicts(exclusions) do
    deps = Mix.Project.config()[:deps] || []

    for %{id: id, check: {:direct_dependency, app}} <- exclusions,
        List.keymember?(deps, app, 0),
        do: id
  end

  @doc "Combine narrow checks with a complete proof run. Never count an exclusion as a passing test."
  @spec assess(Plumbline.Contract.Observation.t(), map()) :: Plumbline.Contract.Observation.t()
  def assess(evidence, %{conflicts: []}), do: evidence

  def assess(evidence, scope) do
    violations =
      for %{id: id, check: {:direct_dependency, app}} <- scope.exclusions,
          id in scope.conflicts do
        %{id: id, message: "Forbidden direct dependency #{inspect(app)} for #{id}"}
      end

    metrics =
      Map.update(evidence.metrics, :missing, length(violations), &(&1 + length(violations)))

    %{evidence | findings: violations ++ evidence.findings, metrics: metrics}
  end

  @doc "Count only the actual technical checks, never declarations that require judgment."
  @spec metrics(map()) :: map()
  def metrics(scope) do
    count = Enum.count(scope.exclusions, & &1.check)

    if count > 0,
      do: %{boundary_checks: count, boundary_violations: length(scope.conflicts)},
      else: %{}
  end

  @doc "Reject an absent or contradictory technical result in fresh or saved evidence."
  @spec valid?(map(), non_neg_integer(), map() | :fresh) :: boolean()
  def valid?(scope, code, metrics) do
    (code != 0 or scope.conflicts == []) and
      (metrics == :fresh or Enum.all?(metrics(scope), fn {k, v} -> metrics[to_string(k)] == v end))
  end

  @doc "Show the rule and the limits of current evidence even if there is no repair."
  @spec rows(map()) :: [map()]
  def rows(report) do
    case List.keyfind(report.plan, :obligations, 0) do
      {_, _, %{settings: %{scope: scope}}} -> describe(report, scope)
      _ -> []
    end
  end

  defp describe(report, scope) do
    row = report.observations["obligations"]

    current =
      report.state == :measured and row != nil and valid?(scope, row.exit_code, row.metrics)

    cases = if current, do: Map.get(row, :cases, []), else: []
    outcomes = Map.new(cases, &{&1["id"], &1["status"]})

    guarantees =
      for r <- scope.requirements, r.must_not do
        ids = for name <- Map.keys(r.cases), do: r.id <> "/" <> name
        statuses = Map.new(ids, &{&1, Map.get(outcomes, &1, "unverified")})

        %{
          id: r.id,
          kind: :must_not,
          must_not: r.must_not,
          reason: r.reason,
          boundary: r.boundary,
          cases: statuses,
          status: status(Map.values(statuses))
        }
      end

    checks = for e <- scope.exclusions, do: exclusion(e, scope, current)
    all = Enum.sort_by(guarantees ++ checks, & &1.id)
    for entry <- all, do: Map.put(entry, :protection, report.behavior.status)
  end

  defp status(statuses) do
    cond do
      "fail" in statuses -> :fail
      Enum.all?(statuses, &(&1 == "pass")) -> :pass
      true -> :unverified
    end
  end

  defp exclusion(e, scope, current) do
    %{
      id: e.id,
      kind: :exclusion,
      capability: e.capability,
      reason: e.reason,
      status: :declared,
      check: check(e, scope, current)
    }
  end

  defp check(%{check: nil}, _, _), do: nil

  defp check(%{check: {:direct_dependency, app}, id: id}, scope, current) do
    status =
      cond do
        not current -> :unverified
        id in scope.conflicts -> :violated
        true -> :clear
      end

    %{forbidden: :direct_dependency, app: app, status: status, scope: @scope, limits: @limits}
  end

  @doc "Render every declared boundary outside the repair limit."
  @spec preview(map()) :: String.t()
  def preview(report) do
    case rows(report) do
      [] ->
        ""

      rows ->
        "\n\nProduct boundaries · Scope changes require maintainer review.\n" <>
          Enum.map_join(rows, "\n", &line/1)
    end
  end

  defp line(%{kind: :must_not} = r) do
    "  #{r.id} · #{r.status} · #{r.boundary} must not #{r.must_not}\n    Reason · #{r.reason}"
  end

  defp line(r) do
    detail =
      case r.check do
        nil ->
          "No technical check. Requires judgment."

        check ->
          "Forbidden direct dependency #{inspect(check.app)} · #{check.status}. #{@scope} #{@limits}"
      end

    "  #{r.id} · declared exclusion · #{r.capability}\n    Reason · #{r.reason}\n    #{detail}"
  end
end
