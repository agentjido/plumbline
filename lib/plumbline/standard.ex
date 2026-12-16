defmodule Plumbline.Standard do
  @moduledoc """
  Ordered objectives for the pilot. A step owns the target and unit.
  A measurement supplies facts only. The order never sets an edit priority.
  """

  alias Plumbline.Contract.Observation
  alias Plumbline.Plan

  defmodule Step do
    @moduledoc "A single objective, in its own units, with optional required identities."
    @enforce_keys [:id, :dimension, :metric, :unit]
    defstruct @enforce_keys ++ [direction: :minimize, target: 0, required: []]

    @type t :: %__MODULE__{
            id: atom(),
            dimension: atom(),
            metric: atom(),
            unit: atom(),
            direction: :minimize | :maximize,
            target: number(),
            required: [String.t()]
          }
  end

  @enforce_keys [:id, :version, :steps]
  defstruct @enforce_keys
  @type t :: %__MODULE__{id: atom(), version: String.t(), steps: [Step.t()]}

  @doc "Resolve the pilot from the project's required obligations and the visible challenge."
  @spec pilot(Plan.t(), boolean()) :: t()
  def pilot(plan, challenge? \\ false) do
    required =
      case List.keyfind(plan, :obligations, 0) do
        {_, _, %{settings: %{required: ids}}} -> Enum.sort(Enum.uniq(ids))
        _ -> []
      end

    steps = [
      %Step{id: :tests, dimension: :implementation, metric: :failures, unit: :tests},
      %Step{id: :credo, dimension: :implementation, metric: :findings, unit: :findings},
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
        required: required
      }
    ]

    %__MODULE__{id: :llmdb_pilot, version: "1.0.0", steps: steps ++ challenges(challenge?)}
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
      "current" => value,
      "gap" => gap,
      "status" => verdict(observation, gap),
      "baseline" => nil,
      "delta" => nil,
      "evidence" => evidence
    }
  end

  defp gap(_, nil), do: nil
  defp gap(%{direction: :minimize, target: target}, value), do: max(value - target, 0)
  defp gap(%{direction: :maximize, target: target}, value), do: max(target - value, 0)

  defp verdict(%{status: :complete}, gap) when gap == 0, do: "pass"
  defp verdict(%{status: :complete}, gap) when is_number(gap), do: "fail"

  defp verdict(%{status: :partial, cases: cases}, _) do
    if Enum.any?(cases, &(&1["status"] == "fail")), do: "fail", else: "unverified"
  end

  defp verdict(_, _), do: "unverified"
end
