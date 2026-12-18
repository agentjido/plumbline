defmodule Plumbline.Behavior.Scenarios do
  @moduledoc "Match named behavior cases to ExUnit results for focused runs and full assessments."

  alias Plumbline.Behavior
  alias Plumbline.Behavior.Boundaries
  alias Plumbline.Contract.Observation
  alias Plumbline.Digest
  alias Plumbline.Plugins.{Obligations, TestEvidence}
  alias Plumbline.Standard.Requirement

  @doc "Identify the local declarations separately from proof edits and show which files the lock covers."
  @spec declarations(map()) :: map()
  def declarations(report) do
    case List.keyfind(report.plan, :obligations, 0) do
      {_, _, %{settings: %{scope: scope, contracts: contracts}}} ->
        features =
          for {id, path} <- scope.features do
            %{id: id, file: path, source: :declaration, protection: report.behavior.status}
          end

        covers =
          for {id, %{boundary: path}} <- scope.covers do
            approved = get_in(report.lock, [:policy, "contract " <> URI.encode(path)])

            %{
              id: id,
              file: path,
              source: :covers,
              protection: protection(approved, contracts[path])
            }
          end

        %{
          specification: specification(scope),
          declaration_issues: scope.issues,
          features: Enum.sort_by(features ++ covers, & &1.id)
        }

      _ ->
        %{specification: nil, features: [], declaration_issues: []}
    end
  end

  defp specification(%{issues: [_ | _]}), do: nil
  defp specification(%{requirements: [], exclusions: []}), do: nil

  defp specification(scope) do
    if scope.exclusions == [],
      do: Digest.hash({scope.requirements, scope.covers}),
      else: Digest.hash({scope.requirements, scope.covers, scope.exclusions})
  end

  defp protection(nil, _), do: :unprotected
  defp protection(hash, hash), do: :protected
  defp protection(_, _), do: :changed

  @doc "Run named local cases without replacing the full assessment or enabling excluded tests."
  @spec run(Obligations.t(), keyword(), function()) :: map()
  def run(scope, opts, command \\ &System.cmd/3) do
    if scope.issues != [], do: Mix.raise(Enum.join(scope.issues, "\n"))
    catalog = rows(scope, Obligations.proofs(scope, []))
    selected = select!(catalog, opts)
    ids = MapSet.new(selected, & &1["id"])
    filters = exclusions(scope, selected)
    evidence = TestEvidence.scenarios(scope, ids, filters, command)
    results = for row <- rows(scope, evidence), row["id"] in ids, do: row
    passed = Enum.count(results, &(&1["status"] == "pass"))
    issues = Enum.map(evidence.findings, &message/1)
    status = if passed == length(selected) and issues == [], do: :pass, else: :fail
    %{status: status, passed: passed, scenarios: results, findings: issues}
  end

  defp message(%{message: text}), do: text
  defp message(text), do: text

  defp select!(catalog, opts) do
    feature = opts[:feature]
    scenario = opts[:scenario]

    candidates =
      for row <- catalog,
          feature in [nil, row["obligation"], basename(row["feature_file"])],
          scenario in [nil, row["scenario"], row["id"]],
          do: row

    case Enum.uniq_by(candidates, & &1["obligation"]) do
      [] ->
        Mix.raise("No matching behavior scenarios. Check the feature and scenario IDs.")

      [_, _ | _] when feature != nil or scenario != nil ->
        Mix.raise("Ambiguous selection. Use --feature with the full obligation ID.")

      _ ->
        candidates
    end
  end

  defp basename(nil), do: nil
  defp basename(path), do: Path.basename(path, ".feature")

  # Mix adds --exclude to the exclusions in test_helper.exs. --only would
  # include matching tests even when the host marked them as offline.
  defp exclusions(scope, selected) do
    obligations = Enum.map(selected, & &1["obligation"])
    names = Enum.map(selected, & &1["scenario"])
    other = for r <- scope.requirements, r.id not in obligations, do: "obligation:" <> r.id

    cases =
      for r <- scope.requirements, {k, _} <- r.cases || %{}, k not in names, do: "scenario:" <> k

    Enum.flat_map(Enum.uniq(other ++ cases), &["--exclude", &1])
  end

  @doc "Attach the feature source and preserve the expected result from the declaration."
  @spec rows(Obligations.t(), Observation.t()) :: [map()]
  def rows(scope, %{status: :error}) do
    for row <- rows(scope, Obligations.proofs(scope, [])),
        do: Map.put(row, "status", "unverified")
  end

  def rows(scope, evidence) do
    requirements = Map.new(scope.requirements, &{&1.id, &1})

    for row <- evidence.cases,
        name = row["scenario"],
        id = row["obligation"],
        requirement = requirements[id] do
      feature = scope.covers[id]
      source = if feature, do: feature.boundary, else: scope.features[id]
      title = if feature, do: feature.must, else: Requirement.statement(requirement)
      result = Map.merge(row, %{"feature" => title, "expected" => requirement.cases[name]})

      if source do
        Map.merge(result, %{
          "feature_file" => source,
          "steps" => (feature || requirement).cases[name]
        })
      else
        result
      end
    end
  end

  @identity ~w(id obligation scenario feature feature_file boundary must_not reason)

  @doc "Check the identities and outcomes of all saved or fresh named cases."
  @spec valid?(Obligations.t(), term(), non_neg_integer()) :: boolean()
  @spec valid?(Obligations.t(), term(), non_neg_integer(), map() | :fresh) :: boolean()
  def valid?(scope, cases, code, metrics \\ :fresh)

  def valid?(scope, cases, code, metrics) when is_list(cases) do
    required = rows(scope, Obligations.proofs(scope, []))

    Boundaries.valid?(scope, code, metrics) and Enum.all?(cases, &valid_case?(&1, code, scope)) and
      identities(required) == identities(cases) and complete?(scope, cases, code, metrics)
  end

  def valid?(_, _, _, _), do: false

  defp identities(rows), do: Enum.frequencies_by(rows, &Map.take(&1, @identity))

  defp valid_case?(
         %{"additional" => [_ | _] = tests, "primary_status" => status} = row,
         code,
         scope
       ) do
    primary = Map.put(row, "status", status)

    valid_row?(primary, code, scope.tests) and
      Enum.all?(tests, &valid_test?(&1, row["id"], code, scope.additional)) and
      row["status"] == Behavior.decisive_test(primary)["status"]
  end

  defp valid_case?(row, code, scope) when is_map(row) do
    not Map.has_key?(row, "additional") and not Map.has_key?(row, "primary_status") and
      valid_row?(row, code, scope.tests)
  end

  defp valid_case?(_, _, _), do: false

  defp valid_test?(%{"test_id" => id, "file" => _, "case_id" => key} = test, key, code, paths),
    do: is_binary(id) and String.trim(id) != "" and valid_row?(test, code, paths)

  defp valid_test?(_, _, _, _), do: false

  defp complete?(scope, cases, code, metrics) do
    extra = Enum.flat_map(cases, &Map.get(&1, "additional", []))
    # A single primary may bind to several obligations. Extra tests bind once.
    primary = MapSet.new(cases, & &1["test_id"])
    ids = MapSet.new(extra, & &1["test_id"])

    MapSet.disjoint?(primary, ids) and MapSet.size(ids) == length(extra) and
      consistent_proofs?(cases, metrics) and
      (metrics == :fresh or Map.get(metrics, "additional_tests", 0) == length(extra)) and
      (code != 0 or scope.additional -- Enum.map(extra, & &1["file"]) == [])
  end

  defp consistent_proofs?(cases, metrics) do
    passed = for %{"must_not" => _, "status" => "pass"} = row <- cases, do: row
    # One ExUnit event can carry several obligations but only one scenario and location.
    tests = MapSet.new(passed, & &1["test_id"])
    bindings = MapSet.new(passed, &Map.take(&1, ~w(test_id scenario file line)))
    additional = Enum.sum_by(passed, &length(Map.get(&1, "additional", [])))

    MapSet.size(tests) == MapSet.size(bindings) and
      enough_evidence?(metrics, length(passed), MapSet.size(tests) + additional)
  end

  defp enough_evidence?(:fresh, _, _), do: true
  defp enough_evidence?(_, 0, _), do: true

  defp enough_evidence?(%{"proofs" => proofs, "tests" => tests}, required, executed),
    do: is_integer(proofs) and proofs >= required and is_integer(tests) and tests >= executed

  defp enough_evidence?(_, _, _), do: false

  defp valid_row?(%{"must_not" => _, "status" => "pass"} = row, code, tests) do
    id = row["test_id"]

    is_binary(id) and String.trim(id) != "" and
      valid_row?(Map.delete(row, "must_not"), code, tests)
  end

  defp valid_row?(%{"status" => status, "file" => file, "line" => line}, code, tests) do
    file in tests and is_integer(line) and line > 0 and
      (status == "pass" or (code != 0 and status in ~w(fail skip excluded unverified)))
  end

  defp valid_row?(%{"status" => status} = row, code, _),
    do: code != 0 and status in ~w(missing duplicate unverified) and not Map.has_key?(row, "file")

  defp valid_row?(_, _, _), do: false
end
