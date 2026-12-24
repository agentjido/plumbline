# Attribution adapted from Covenant.Mutate.Matrix. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Plugins.Mutation.Matrix do
  @moduledoc false
  alias Plumbline.Plugins.Mix.Test.Events
  alias Plumbline.Plugins.Mutation.{Mutant, Mutator, Operators, Target}

  @doc "Bind each verdict to its edit, loaded code and baseline case identities."
  @spec validate!(map(), map()) :: [map()]
  def validate!(plan, report) do
    retry = "Run mix plumbline.mutate #{plan.name}."

    unless is_map(report) and report["fingerprint"] == plan.fingerprint,
      do: raise(ArgumentError, "Stale mutation evidence. #{retry}")

    rows = report["results"]

    unless is_list(rows) and length(rows) == length(plan.variants) and
             report["verified_original"] == true and
             (plan[:diagnostic] || report["focused"] == false) do
      raise ArgumentError, "Incomplete mutation evidence. #{retry}"
    end

    outcomes =
      for {row, variant} <- Enum.zip(rows, plan.variants),
          suite <- plan.suites,
          do: outcome!(row, hd(rows), variant, suite, plan)

    verify_controls!(rows, plan)
    verify_code!(rows, plan, retry)
    outcomes
  end

  defp verify_controls!(_, %{controls: []}), do: :ok

  defp verify_controls!([base | _] = rows, plan) do
    for {row, variant} <- Enum.zip(rows, plan.variants), Target.compare?(plan, row) do
      outcome!(row, hd(rows), variant, {"control", plan.controls}, plan)
    end

    primary = MapSet.new(base["exunit"]["tests"], & &1["key"])

    if Enum.any?(base["control"]["tests"], &MapSet.member?(primary, &1["key"])),
      do: raise(ArgumentError, "Control cases must be independent of the primary suite.")
  end

  defp verify_code!([original | rows], plan, retry) do
    changes = Enum.zip(tl(plan.variants), rows)

    for {suite, _} <- plan.suites do
      field = if suite == "lynx", do: "translation", else: "beam"

      groups =
        changes
        |> Enum.group_by(fn {_, row} -> row[suite][field] end, fn {{_, edit}, _} -> edit end)
        |> Map.delete(nil)

      if groups == %{} or Map.has_key?(groups, original[suite][field]) or
           Enum.any?(Map.values(groups), &different_changes?(&1, plan.asts)),
         do: raise(ArgumentError, "Incomplete or duplicate mutation #{field} evidence. #{retry}")
    end
  end

  # Deleting either element of [1, 1] produces the same code at two valid sites.
  defp different_changes?([_], _), do: false

  defp different_changes?(edits, asts) do
    changes =
      for edit <- edits, uniq: true do
        {edit.file, asts[edit.file] |> Mutator.apply(edit) |> Operators.unwrap()}
      end

    length(changes) > 1
  end

  defp outcome!(row, baseline, {site, edit}, {suite, files}, plan) do
    run = if is_map(row), do: row[suite]

    unless is_map(run) and row["site"] == site and row["mutation"] == metadata(edit) and
             valid?(run, baseline[suite], row["exunit"], edit, suite, plan) do
      reason = if is_map(run), do: run["status"]

      raise ArgumentError,
            "Incomplete mutation evidence for #{plan.name} #{site} (#{suite} #{inspect(reason)}). Run mix plumbline.mutate #{plan.name}."
    end

    %{site: site, suite: suite, file: Enum.join(files, ", "), status: run["status"]}
  end

  @doc false
  @spec metadata(Mutant.t() | nil) :: map() | nil
  def metadata(nil), do: nil
  def metadata(edit), do: Mutant.to_map(edit)

  defp valid?(
         %{"status" => "invalid", "id" => id} = run,
         _,
         %{"status" => "invalid", "detail" => reason} = exunit,
         %{id: id},
         _,
         %{auto: true}
       ),
       do:
         run == exunit and is_binary(reason) and reason != "" and
           Map.take(run, ~w(beam tests translation)) == %{}

  # A test file that crashed while loading the mutated code has no case results.
  defp valid?(%{"status" => "load_error", "id" => id} = run, _, exunit, %{id: id}, suite, _)
       when suite in ["exunit", "control"] do
    is_binary(run["detail"]) and run["detail"] != "" and digest?(run["beam"]) and
      run["beam"] == exunit["beam"] and Map.take(run, ~w(tests translation)) == %{}
  end

  defp valid?(run, original, exunit, edit, suite, plan) do
    id = if edit, do: edit.id, else: "baseline"

    run["id"] == id and run["status"] in allowed(suite, is_nil(edit)) and
      credit?(run, plan, suite) and valid_tests?(run, original, run["credit"] == "partial") and
      digest?(run["beam"]) and run["beam"] == exunit["beam"] and
      (suite != "lynx" or digest?(run["translation"]))
  end

  defp credit?(%{"credit" => "exact"}, _, _), do: true

  defp credit?(%{"credit" => "partial", "status" => status}, %{fail_fast: true}, suite),
    do: suite != "control" and status in ~w(detected proof_rejected)

  defp credit?(_, _, _), do: false

  defp allowed(_, true), do: ["passed"]
  defp allowed("lynx", false), do: ~w(proof_rejected survived)
  defp allowed("control", false), do: ~w(detected survived timeout)
  defp allowed("exunit", false), do: ~w(detected survived timeout)
  defp digest?(value), do: is_binary(value) and Regex.match?(~r/\A[A-F0-9]{32}\z/, value)

  defp valid_tests?(
         %{"total" => n, "tests" => [_ | _] = tests} = run,
         %{"tests" => original},
         partial?
       ) do
    is_list(original) and length(tests) == n and Enum.all?(tests, &test?/1) and
      length(Enum.uniq_by(tests, & &1["key"])) == n and
      (partial? or n == length(original)) and
      identity(tests) -- identity(original) == [] and
      consistent?(run["status"], Enum.map(tests, & &1["outcome"]))
  end

  defp valid_tests?(_, _, _), do: false

  defp consistent?(status, outcomes) when status in ~w(detected proof_rejected),
    do: "failed" in outcomes

  defp consistent?("timeout", outcomes), do: "timeout" in outcomes and "failed" not in outcomes
  defp consistent?(_, outcomes), do: Enum.all?(outcomes, &(&1 == "passed"))

  defp test?(%{"outcome" => "timeout"} = row), do: test?(%{row | "outcome" => "failed"})

  defp test?(%{"key" => key, "requirements" => ids, "time_us" => us} = row)
       when is_binary(key) and key != "" and is_integer(us) and us >= 0 and is_list(ids) do
    Events.valid?(row) and Enum.all?(ids, &is_binary/1) and row["outcome"] in ~w(passed failed)
  end

  defp test?(_), do: false

  @doc false
  @spec identity([map()]) :: [map()]
  def identity(tests), do: Enum.map(tests, &Map.drop(&1, ~w(time_us outcome))) |> Enum.sort()

  @doc "Ignore timing when comparing unmodified suites across fresh VMs."
  @spec baseline(map()) :: tuple()
  def baseline(run), do: {run["beam"], run["translation"], identity(run["tests"])}

  @doc "Calculate complete credit separately for ExUnit and Lean."
  @spec build(map(), [map()]) :: map()
  def build(plan, [baseline | rows]) do
    Map.new(plan.suites, fn {suite, _} ->
      tests = baseline[suite]["tests"]
      changes = Enum.map(rows, &credit(&1["mutation"], &1[suite]))
      exact = Enum.filter(changes, &(&1.credit == "exact"))

      stats =
        for test <- tests, into: %{} do
          {test["key"], stats(exact, :killed_by, test["key"])}
        end

      requirements =
        for id <- Enum.flat_map(tests, & &1["requirements"]), into: %{} do
          {id, stats(exact, :requirements, id)}
        end

      blind =
        for test <- tests, !plan[:fail_fast], stats[test["key"]].unique == 0 do
          %{test: test["key"], declared: test["tags"]["mutation_blind"]}
        end

      {suite,
       %{
         mutants: changes,
         tests: stats,
         requirements: requirements,
         blind: blind,
         summary: Enum.frequencies_by(changes, & &1.status)
       }}
    end)
  end

  defp credit(edit, run) do
    failures =
      for test <- run["tests"] || [],
          test["outcome"] == "failed" and
            run["status"] in ~w(detected proof_rejected),
          do: test

    %{
      id: edit["id"],
      at: edit["at"],
      operator: edit["operator"],
      from: edit["from"],
      to: edit["to"],
      module: edit["module"],
      function: edit["function"],
      status: run["status"],
      credit: run["credit"],
      killed_by: Enum.map(failures, & &1["key"]),
      timeouts: for(test <- run["tests"] || [], test["outcome"] == "timeout", do: test["key"]),
      reason: run["detail"],
      requirements: Enum.flat_map(failures, & &1["requirements"]) |> Enum.uniq() |> Enum.sort()
    }
  end

  defp stats(rows, field, key) do
    hits = for row <- rows, key in row[field], do: row.id
    unique = for row <- rows, row[field] == [key], do: row.id
    %{killed: length(hits), unique: length(unique), mutants: hits, unique_mutants: unique}
  end

  @doc "Export the ExUnit kill matrix. Keep each Lynx outcome in its own suite."
  @spec export(map(), map()) :: map()
  def export(report, review) do
    [baseline | rows] = report["results"]
    matrix = review.matrix["exunit"]
    changes = Enum.zip_with(rows, matrix.mutants, &export_edit(&1["mutation"], &2))
    survivors = Enum.map(review.cases, &export_case(&1, rows))
    unsorted = for row <- survivors, is_nil(row.sort), do: "#{row.id} #{row.suite} needs review"

    Map.merge(report, %{
      "component" => report["target"],
      "baseline" => %{tests: baseline["exunit"]["total"], ms: baseline["exunit"]["duration_ms"]},
      "timeout_ms" => Enum.max(for row <- rows, do: row["exunit"]["timeout_ms"]),
      "summary" => summary(matrix, Enum.filter(survivors, &(&1.suite == "exunit"))),
      "mutants" => changes,
      "obligations" => matrix.requirements,
      "tests" => export_tests(baseline["exunit"]["tests"], matrix, report["fail_fast"]),
      "survivors" => survivors,
      "problems" => unsorted,
      "matrix" => review.matrix
    })
  end

  defp export_edit(edit, row) do
    Map.merge(edit, %{
      "verdict" => if(row.status == "detected", do: "killed", else: row.status),
      "killed_by" => row.killed_by,
      "credit" => row.credit,
      "timeouts" => row.timeouts,
      "reason" => row.reason,
      "obligations" => row.requirements
    })
  end

  defp export_case(row, rows) do
    edit = Enum.find(rows, &(&1["site"] == row.site))["mutation"]

    %{
      id: edit["id"],
      at: edit["at"],
      operator: edit["operator"],
      site: row.site,
      mutation: "`#{edit["from"]}` → `#{edit["to"]}`",
      suite: row.suite,
      verdict: row.status,
      reach: row.reach,
      control: row.control,
      failed: row.failed,
      sort: row.review["decision"],
      reason: row.review["reason"]
    }
  end

  defp export_tests(tests, matrix, partial?) do
    Map.new(tests, fn test ->
      stats = matrix.tests[test["key"]]

      info = %{
        "kills" => stats.killed,
        "unique_kills" => stats.unique,
        "mutants" => stats.mutants,
        "unique_mutants" => stats.unique_mutants,
        "obligations" => test["requirements"],
        "mutation_blind" => test["tags"]["mutation_blind"] || if(!partial?, do: stats.unique == 0)
      }

      {test["key"], Map.merge(test, info)}
    end)
  end

  defp summary(matrix, survivors) do
    killed = Map.get(matrix.summary, "detected", 0)
    denominator = killed + length(survivors)
    unsorted = Enum.count(survivors, &is_nil(&1.sort))

    %{
      mutants: length(matrix.mutants),
      killed: killed,
      survived: Map.get(matrix.summary, "survived", 0),
      timeouts: Map.get(matrix.summary, "timeout", 0),
      invalid: Map.get(matrix.summary, "invalid", 0),
      load_errors: Map.get(matrix.summary, "load_error", 0),
      partial: Enum.count(matrix.mutants, &(&1.credit == "partial")),
      annotated: length(survivors) - unsorted,
      unsorted: unsorted,
      score: if(denominator > 0, do: Float.round(killed / denominator, 4))
    }
  end
end
