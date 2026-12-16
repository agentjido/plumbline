defmodule Plumbline.Standard do
  @moduledoc """
  Ordered objectives for an Elixir project. A step owns the target and unit.
  A measurement supplies facts only. The order never sets an edit priority.
  """

  alias Plumbline.Contract.Observation
  alias Plumbline.Plan
  alias Plumbline.Plugins.Obligations

  defmodule Step do
    @moduledoc "A single objective, in its own units, with optional required identities."
    @enforce_keys [:id, :dimension, :metric, :unit]
    defstruct @enforce_keys ++ [direction: :minimize, target: 0, required: [], preserve: nil]

    @type t :: %__MODULE__{
            id: atom(),
            dimension: atom(),
            metric: atom(),
            unit: atom(),
            direction: :minimize | :maximize,
            target: number(),
            required: [String.t()],
            preserve: :no_new_findings | :passing_cases | nil
          }
  end

  @enforce_keys [:id, :version, :steps, :obligations]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: atom(),
          version: String.t(),
          steps: [Step.t()],
          obligations: Obligations.t()
        }

  @doc "Resolve the standard from package declarations, required IDs and the visible challenge."
  @spec for_project(Plan.t(), boolean()) :: t()
  def for_project(plan, challenge? \\ false) do
    required =
      case List.keyfind(plan, :obligations, 0) do
        {_, _, %{settings: %{required: ids}}} -> Enum.sort(Enum.uniq(ids))
        _ -> []
      end

    scope = Obligations.resolve(required)
    required = Obligations.ids(scope)
    scenarios = for r <- scope.requirements, name <- Map.keys(r.cases), do: r.id <> "/" <> name
    proofs = Enum.sort(scope.covenants ++ scope.missing ++ scenarios)

    steps = [
      %Step{id: :tests, dimension: :implementation, metric: :failures, unit: :tests},
      %Step{
        id: :credo,
        dimension: :implementation,
        metric: :findings,
        unit: :findings,
        preserve: :no_new_findings
      },
      %Step{
        id: :obligations,
        dimension: :specification,
        metric: :issues,
        unit: :issues,
        required: required
      },
      %Step{
        id: :obligation_tests,
        dimension: :conformance,
        metric: :missing,
        unit: :obligations,
        required: proofs,
        preserve: :passing_cases
      }
    ]

    %__MODULE__{
      id: :elixir,
      version: "2.0.0",
      steps: steps ++ challenges(challenge?),
      obligations: scope
    }
  end

  defp challenges(false), do: []

  defp challenges(true) do
    [
      %Step{
        id: :defect_detection,
        dimension: :conformance,
        metric: :detected,
        direction: :maximize,
        target: 1,
        unit: :defects,
        required: ["lookup.exact_follows_alias"]
      }
    ]
  end

  @doc "Evaluate one observation without running a tool or changing the standard."
  @spec assess(Step.t(), Observation.t()) :: map()
  def assess(step, observation) do
    evidence = Observation.evidence(observation)
    value = evidence["metrics"][to_string(step.metric)]
    gap = gap(step, value)

    %{
      "id" => to_string(step.id),
      "dimension" => to_string(step.dimension),
      "metric" => to_string(step.metric),
      "unit" => to_string(step.unit),
      "direction" => to_string(step.direction),
      "target" => step.target,
      "required" => step.required,
      "preserve" => if(step.preserve, do: to_string(step.preserve)),
      "current" => value,
      "gap" => gap,
      "status" => verdict(step, observation, gap),
      "baseline" => nil,
      "delta" => nil,
      "evidence" => evidence
    }
  end

  defp gap(_, nil), do: nil
  defp gap(%{direction: :minimize, target: target}, value), do: max(value - target, 0)
  defp gap(%{direction: :maximize, target: target}, value), do: max(target - value, 0)

  defp verdict(step, %{status: :complete, cases: cases}, gap) when gap == 0 do
    identities =
      for item <- cases, item["status"] in ~w(pass declared detected) do
        if step.id == :obligation_tests and is_nil(item["test_id"]),
          do: item["obligation"],
          else: item["id"]
      end

    if step.required -- identities == [], do: "pass", else: "unverified"
  end

  defp verdict(_, %{status: :complete}, gap) when is_number(gap), do: "fail"

  defp verdict(_, %{status: :partial, cases: cases}, _) do
    if Enum.any?(cases, &(&1["status"] == "fail")), do: "fail", else: "unverified"
  end

  defp verdict(_, _, _), do: "unverified"
end
