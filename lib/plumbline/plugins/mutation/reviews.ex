defmodule Plumbline.Plugins.Mutation.Reviews do
  @moduledoc false
  alias Plumbline.Plugins.Mutation.{Matrix, Mutant}

  @kinds ~w(equivalent test_gap proof_gap log-only dead-code timeout load-error evaluation-gap decision-hole unpromised)

  @words %{"timeout" => "timed out in", "load_error" => "crashed test loading in"}

  @doc "Resolve declarations on the full profile before selecting surviving sites."
  @spec analyze(map(), [map()], [map()]) :: map()
  def analyze(plan, rows, outcomes) do
    survived = Enum.filter(outcomes, &(&1.status in ~w(survived timeout load_error)))
    decisions = decisions!(plan, survived)
    cases = triage(plan, rows, survived, decisions)

    open =
      for row <- cases, row.review["decision"] not in ~w(equivalent load-error) do
        site =
          if plan.auto or length(plan.sources) > 1,
            do: row.site,
            else: "#{plan.source}:#{row.site}"

        words = Map.get(@words, row.status, "survived")
        "#{site} #{words} #{row.suite}. Review #{row.file}. #{hint(row)}"
      end

    counts =
      outcomes
      |> Enum.reject(&(&1.site == "baseline"))
      |> Enum.group_by(& &1.suite, & &1.status)
      |> Map.new(fn {suite, statuses} -> {suite, Enum.frequencies(statuses)} end)

    %{
      target: plan.name,
      results: rows,
      survivors: open,
      cases: cases,
      counts: counts,
      matrix: Matrix.build(plan, rows)
    }
  end

  defp triage(plan, rows, survived, decisions) do
    by_site = Map.new(rows, &{&1["site"], &1})
    calls = hd(rows)["exunit"]["reach"] || %{}

    survived
    |> Enum.map(fn row ->
      result = by_site[row.site]
      edit = result["mutation"]
      function = "#{edit["module"]}.#{edit["function"]}"
      control = if plan.controls != [] and row.status == "survived", do: result["control"]
      failed = for %{"outcome" => "failed", "key" => key} <- control["tests"] || [], do: key

      Map.merge(row, %{
        review: decisions[{row.site, row.suite}],
        reach: reach(calls, function),
        control: control["status"] || "unmeasured",
        failed: failed
      })
    end)
    |> Enum.sort_by(&priority/1)
  end

  defp reach(calls, name) do
    case calls do
      %{^name => value} when value in ["called", "uncalled"] -> value
      _ -> "unknown"
    end
  end

  defp priority(row) do
    {row.reach == "uncalled", row.control == "detected", row.control == "timeout",
     row.reach == "unknown"}
  end

  @doc "Suggest a comparison without treating a function call as a hit on the changed line."
  @spec hint(map()) :: String.t()
  def hint(%{failed: [test | _]}), do: "Compare with the failing control #{test}."
  def hint(%{control: "timeout"}), do: "Investigate the control timeout."
  def hint(%{reach: "uncalled"}), do: "Check why ExUnit did not call the function."

  def hint(%{control: "survived"}),
    do: "Controls also missed this change. Check the boundary input."

  def hint(%{reach: "called"}), do: "ExUnit called the function. Check the changed branch."
  def hint(_), do: "Check whether the tests exercise the changed expression."

  defp decisions!(plan, survivors) do
    scope = %{
      path: plan.reviews,
      sites: tl(plan[:all_variants] || plan.variants),
      included: MapSet.new(tl(plan.variants), &elem(&1, 0)),
      suites: MapSet.new(plan.suites, &elem(&1, 0)),
      survivors: MapSet.new(survivors, &{&1.site, &1.suite}),
      timeouts: for(row <- survivors, row.status == "timeout", do: {row.site, row.suite}),
      load_errors: for(row <- survivors, row.status == "load_error", do: {row.site, row.suite})
    }

    plan.reviews |> read!() |> Enum.reduce(%{}, &decision!(&1, &2, scope))
  end

  defp read!(path) do
    case File.read(path) do
      {:error, :enoent} ->
        []

      {:ok, json} ->
        decode!(json, path)

      {:error, reason} ->
        raise File.Error, reason: reason, action: "read", path: path
    end
  end

  defp decode!(json, path) do
    push = fn key, value, fields ->
      if List.keymember?(fields, key, 0),
        do: raise(ArgumentError, "Duplicate review field #{key} in #{path}.")

      [{key, value} | fields]
    end

    case JSON.decode(json, nil, object_push: push) do
      {rows, nil, ""} when is_list(rows) -> rows
      _ -> raise ArgumentError, "Expected a JSON review list in #{path}."
    end
  end

  defp decision!(%{"suite" => suite, "decision" => kind, "reason" => reason} = row, acc, scope)
       when kind in @kinds and is_binary(reason) do
    matches = match_sites(Map.drop(row, ~w(suite decision reason)), scope, suite, kind)

    unless matches != [] and suite in scope.suites and String.trim(reason) != "",
      do: raise(ArgumentError, "Stale, ambiguous or incomplete review in #{scope.path}.")

    for site <- matches, site in scope.included, reduce: acc do
      reviews ->
        key = {site, suite}

        kind!(key, kind, scope)

        unless key in scope.survivors and not Map.has_key?(reviews, key),
          do: raise(ArgumentError, "Stale or duplicate review for #{site} in #{scope.path}.")

        Map.put(reviews, key, row)
    end
  end

  defp decision!(_, _, scope),
    do: raise(ArgumentError, "Invalid survivor review in #{scope.path}.")

  defp kind!(key, kind, scope) do
    if key in scope.timeouts != (kind == "timeout"),
      do: raise(ArgumentError, "Timeout review must match a timed-out case in #{scope.path}.")

    if key in scope.load_errors != (kind == "load-error"),
      do: raise(ArgumentError, "Load-error review must match a load crash in #{scope.path}.")
  end

  defp match_sites(%{"site" => site} = key, scope, _, _) when map_size(key) == 1,
    do: for({^site, _} <- scope.sites, do: site)

  defp match_sites(%{"at" => at, "operator" => op, "mutation" => change} = key, scope, _, _)
       when map_size(key) == 3 do
    matches =
      for {site, edit} <- scope.sites,
          Mutant.at(edit) == at,
          to_string(edit.operator) == op,
          Mutant.mutation(edit) == change,
          do: site

    if length(matches) == 1, do: matches, else: []
  end

  defp match_sites(%{"target" => target} = key, scope, suite, "decision-hole")
       when map_size(key) == 1 do
    for {site, edit} <- scope.sites,
        target == edit.file or
          (length(Mutant.modules(edit)) == 1 and target in [edit.module | units(edit)]),
        {site, suite} in scope.survivors or site not in scope.included,
        do: site
  end

  defp match_sites(%{"unit" => unit, "mutation" => "*"} = key, scope, suite, "unpromised")
       when map_size(key) == 2 do
    for {site, edit} <- scope.sites,
        unit in units(edit),
        {site, suite} in scope.survivors or site not in scope.included,
        do: site
  end

  defp match_sites(%{"unit" => unit, "from" => from, "to" => to} = row, scope, _, _)
       when map_size(row) == 3 or (map_size(row) == 4 and is_map_key(row, "occurrence")) do
    sites =
      for {site, edit} <- scope.sites,
          unit in units(edit),
          edit.from == from,
          edit.to == to,
          do: site

    case {Map.fetch(row, "occurrence"), sites} do
      {:error, [_]} -> sites
      {{:ok, n}, _} when is_integer(n) and n > 0 -> Enum.slice(sites, n - 1, 1)
      _ -> []
    end
  end

  defp match_sites(_, _, _, _), do: []

  defp units(%{function: nil} = edit), do: Mutant.modules(edit)
  defp units(edit), do: for(mod <- Mutant.modules(edit), do: "#{mod}.#{edit.function}")
end
