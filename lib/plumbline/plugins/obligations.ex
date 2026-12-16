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
      paths: paths ++ tests
    }
  end

  @doc "Return stable obligation IDs, including missing declarations."
  @spec ids(t()) :: [String.t()]
  def ids(scope) do
    Enum.sort(Map.keys(scope.covenants) ++ scope.missing ++ Enum.map(scope.requirements, & &1.id))
  end

  @doc "Report structural specification gaps separately from execution."
  @spec declarations(t()) :: Observation.t()
  def declarations(scope) do
    local = for r <- scope.requirements, do: Map.put(declaration(r.id, r), "cases", r.cases)
    covenants = for {id, c} <- Enum.sort(scope.covenants), do: declaration(id, c)
    missing = for id <- scope.missing, do: %{"id" => id, "status" => "missing"}

    %Observation{
      metrics: %{issues: length(scope.issues)},
      findings: scope.issues,
      cases: local ++ covenants ++ missing
    }
  end

  defp declaration(id, requirement) do
    %{
      "id" => id,
      "boundary" => requirement.boundary,
      "must" => requirement.must,
      "status" => "declared"
    }
  end

  @doc "Bind each expected scenario to exactly one test in the behavior directory."
  @spec proofs(t(), [map()]) :: Observation.t()
  def proofs(scope, rows) do
    executed = Enum.count(rows, &(&1["status"] in ~w(pass fail)))
    tests = MapSet.new(scope.tests)
    {local, other} = Enum.split_with(rows, &MapSet.member?(tests, &1["file"]))
    groups = Enum.group_by(local, &{&1["obligation"], &1["scenario"]})
    expected = scenarios(scope.requirements, groups)
    cases = expected ++ covenant_proofs(scope, other)

    unexpected =
      for row <- other,
          not Map.has_key?(scope.covenants, row["obligation"]),
          row["status"] in ~w(fail unverified),
          do: finding(row)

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

  defp scenarios(requirements, groups) do
    for r <- requirements, {name, expected} <- Enum.sort(r.cases) do
      item = %{
        "id" => r.id <> "/" <> name,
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
    row |> proof_status() |> Map.merge(item) |> Map.put("test_id", row["id"])
  end

  defp bind(item, rows) do
    Map.merge(item, %{"status" => "duplicate", "test_ids" => Enum.map(rows, & &1["id"])})
  end

  defp proof_status(%{"status" => "fail", "failure" => "assertion"} = row), do: row
  defp proof_status(%{"status" => "fail"} = row), do: Map.put(row, "status", "unverified")
  defp proof_status(row), do: row

  defp unbound(rows, expected) do
    declared = MapSet.new(expected, &{&1["obligation"], &1["scenario"]})

    for row <- rows, not MapSet.member?(declared, {row["obligation"], row["scenario"]}) do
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
