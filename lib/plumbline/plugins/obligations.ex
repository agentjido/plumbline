defmodule Plumbline.Plugins.Obligations do
  @moduledoc "Resolve the complete set of written requirements before observing any test."

  alias Plumbline.Behavior
  alias Plumbline.Contract.Observation
  alias Plumbline.Plugins.Inventory
  alias Plumbline.Standard.Requirement

  defstruct requirements: [], covenants: %{}, missing: [], issues: [], tests: [], paths: []

  @type t :: %__MODULE__{
          requirements: [Requirement.t()],
          covenants: %{String.t() => Inventory.covenant()},
          missing: [String.t()],
          issues: [String.t()],
          tests: [Path.t()],
          paths: [Path.t()]
        }

  @doc "Combine local requirements with Covenant declarations and any additional required IDs."
  @spec resolve([String.t()]) :: t()
  def resolve(required) do
    {requirements, tests, errors} = Behavior.load()
    local = Enum.map(requirements, & &1.id)
    {paths, covenants, issues} = Inventory.obligations(Enum.uniq(required) -- local)
    declared = Map.keys(covenants)
    duplicates = for id <- local, id in declared, do: "duplicate obligation #{id}"
    issues = errors ++ issues ++ duplicates
    missing = Enum.uniq(required) -- (local ++ declared)
    empty = issues == [] and local == [] and declared == []

    %__MODULE__{
      requirements: requirements,
      covenants: Map.drop(covenants, local),
      missing: Enum.sort(missing),
      issues: if(empty, do: ["No declared obligations"], else: Enum.sort(issues)),
      tests: tests,
      paths: proof_paths(paths, tests)
    }
  end

  defp proof_paths([], tests), do: tests

  defp proof_paths(paths, tests) do
    # Add configured local proof locations. Always keep the original suites.
    root = Application.get_env(:covenant, :root) || "."
    configured = List.wrap(Application.get_env(:covenant, :test_paths))

    extra =
      for entry <- configured,
          is_binary(entry),
          pattern = entry |> Path.expand(root) |> Path.relative_to_cwd(),
          pattern == "test" or String.starts_with?(pattern, "test/"),
          path <- Path.wildcard(pattern),
          File.dir?(path) or String.ends_with?(path, "_test.exs"),
          do: path

    all = Enum.uniq(paths ++ tests ++ extra)
    directories = for path <- all, File.dir?(path), do: path <> "/"
    Enum.reject(all, &String.starts_with?(&1, directories))
  end

  @doc "Return stable obligation IDs, including missing declarations."
  @spec ids(t()) :: [String.t()]
  def ids(scope) do
    Enum.sort(Map.keys(scope.covenants) ++ scope.missing ++ Enum.map(scope.requirements, & &1.id))
  end

  @doc "Normalize both forms of declaration before matching proofs or selecting code."
  @spec entries(t()) :: [map()]
  def entries(scope) do
    local =
      for r <- scope.requirements do
        %{
          id: r.id,
          boundary: r.boundary,
          must: r.must,
          cases: r.cases,
          path: "test/plumbline/standard.exs",
          modules: aliases(r.boundary)
        }
      end

    contracts = for {id, c} <- Enum.sort(scope.covenants), do: Map.merge(c, %{id: id, cases: nil})
    local ++ contracts
  end

  defp aliases(boundary) do
    ~r/\b[A-Z]\w*(?:\.[A-Z]\w*)*\b/
    |> Regex.scan(boundary)
    |> List.flatten()
    |> Enum.uniq()
  end

  @doc "List every required proof independently of the tests present."
  @spec proof_ids(t()) :: [String.t()]
  def proof_ids(scope) do
    named = for r <- scope.requirements, {name, _} <- cases(r), do: key(r.id, name)
    Enum.sort(Map.keys(scope.covenants) ++ scope.missing ++ named)
  end

  defp key(id, nil), do: id
  defp key(id, name), do: id <> "/" <> name
  defp cases(r), do: Enum.sort(r.cases || %{nil => r.must})

  @doc "Report structural specification gaps separately from execution."
  @spec declarations(t()) :: Observation.t()
  def declarations(scope) do
    active = for r <- entries(scope), do: declaration(r)
    missing = for id <- scope.missing, do: %{"id" => id, "status" => "missing"}

    %Observation{
      metrics: %{issues: length(scope.issues)},
      findings: scope.issues,
      cases: active ++ missing
    }
  end

  defp declaration(requirement) do
    row = %{
      "id" => requirement.id,
      "boundary" => requirement.boundary,
      "must" => requirement.must,
      "status" => "declared"
    }

    if requirement.cases, do: Map.put(row, "cases", requirement.cases), else: row
  end

  @doc "Bind each expected scenario to exactly one test in the behavior directory."
  @spec proofs(t(), [map()]) :: Observation.t()
  def proofs(scope, rows) do
    executed = Enum.count(rows, &(&1["status"] in ~w(pass fail)))
    tests = MapSet.new(scope.tests)
    rows = Enum.flat_map(rows, &bindings/1)
    {local, other} = Enum.split_with(rows, &MapSet.member?(tests, &1["file"]))
    groups = Enum.group_by(local, &case_key/1)
    expected = scenarios(scope.requirements, groups)
    cases = expected ++ covenant_proofs(scope, other)

    unexpected =
      for row <- other,
          not Map.has_key?(scope.covenants, row["obligation"]),
          row["status"] in ~w(fail unverified) or undeclared?(row),
          do: unexpected(row)

    unknown = scope.issues ++ unbound(local, expected) ++ unexpected
    gaps = Enum.reject(cases, &(&1["status"] == "pass"))
    partial = cases == [] or unknown != [] or Enum.any?(gaps, &(&1["status"] != "fail"))
    missing = gaps |> Enum.map(& &1["obligation"]) |> Enum.uniq() |> length()

    metrics =
      if cases == [], do: %{executed: executed}, else: %{executed: executed, missing: missing}

    %Observation{
      metrics: metrics,
      status: if(partial, do: :partial, else: :complete),
      cases: cases,
      findings: Enum.map(gaps, &finding/1) ++ unknown
    }
  end

  # A proof can cover more than one obligation. Give each binding its own
  # comparison ID while keeping the ExUnit identity for the mutation worker.
  defp bindings(%{"obligation" => [id]} = row), do: [Map.put(row, "obligation", id)]

  defp bindings(%{"obligation" => [_, _ | _] = ids} = row) do
    for id <- ids do
      Map.merge(row, %{"obligation" => id, "id" => key(row["id"], id), "test_id" => row["id"]})
    end
  end

  defp bindings(row), do: [row]

  defp undeclared?(%{"file" => "test/contracts/proofs/" <> _}), do: true

  defp undeclared?(%{"file" => "test/contracts/" <> _} = row),
    do: row["obligation"] not in [nil, ""] or row["invalid_obligation"] == true

  defp undeclared?(_), do: false

  defp unexpected(%{"file" => "test/contracts/proofs/" <> _, "obligation" => ""} = row)
       when not is_map_key(row, "invalid_obligation"),
       do: %{finding(row) | message: "Missing obligation for #{row["id"]}"}

  defp unexpected(row) do
    if undeclared?(row),
      do: %{finding(row) | message: "Undeclared obligation for #{row["id"]}"},
      else: finding(row)
  end

  defp scenarios(requirements, groups) do
    for r <- requirements, {name, expected} <- cases(r) do
      item = %{
        "id" => key(r.id, name),
        "obligation" => r.id,
        "scenario" => name,
        "boundary" => r.boundary,
        "expected" => expected
      }

      bind(item, Map.get(groups, {r.id, name}, []))
    end
  end

  defp bind(item, []), do: Map.put(item, "status", "missing")

  defp bind(item, [row]) do
    row |> proof_status() |> Map.merge(item) |> Map.put_new("test_id", row["id"])
  end

  defp bind(item, rows) do
    Map.merge(item, %{"status" => "duplicate", "test_ids" => Enum.map(rows, & &1["id"])})
  end

  defp proof_status(%{"status" => "fail", "failure" => "assertion"} = row), do: row
  defp proof_status(%{"status" => "fail"} = row), do: Map.put(row, "status", "unverified")
  defp proof_status(row), do: row

  defp case_key(%{"invalid_scenario" => true} = row), do: {row["obligation"], :invalid}
  defp case_key(row), do: {row["obligation"], row["scenario"]}

  defp unbound(rows, expected) do
    declared = MapSet.new(expected, &{&1["obligation"], &1["scenario"]})

    for row <- rows, not MapSet.member?(declared, case_key(row)) do
      %{
        id: row["id"],
        file: row["file"],
        line: row["line"],
        message: "Undeclared behavior case #{row["id"]}"
      }
    end
  end

  defp covenant_proofs(scope, rows) do
    groups = Enum.group_by(rows, & &1["obligation"])

    declared =
      for {id, c} <- Enum.sort(scope.covenants),
          row <- Map.get(groups, id, [absent(id)]) do
        Map.merge(proof_status(row), %{"boundary" => c.boundary, "expected" => c.must})
      end

    declared ++ Enum.map(scope.missing, &absent/1)
  end

  defp absent(id), do: %{"id" => id, "obligation" => id, "status" => "missing"}

  defp finding(%{"status" => "missing", "id" => id}),
    do: %{id: id, message: "missing passing test #{id}"}

  defp finding(%{"status" => "duplicate", "id" => id}),
    do: %{id: id, message: "duplicate tests for #{id}"}

  defp finding(row) do
    %{
      id: row["id"],
      message: "#{row["id"]} #{row["failure"] || row["status"]} #{row["name"]}",
      file: row["file"],
      line: row["line"]
    }
  end
end
