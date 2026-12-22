defmodule Plumbline.Standard do
  @moduledoc """
  Ordered objectives for an Elixir project. A step owns the target and unit.
  A measurement supplies facts only. The order never sets an edit priority.
  """

  alias Plumbline.Contract.Observation
  alias Plumbline.Ladder
  alias Plumbline.Measurement
  alias Plumbline.Plan
  alias Plumbline.Plugins.Obligations
  alias Plumbline.Standards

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

  @doc "Project the CI plan into ordered, measurable objectives. No extra policy file is needed."
  @spec for_project(Plan.t(), keyword()) :: t()
  def for_project(plan, opts \\ []) do
    scope =
      case List.keyfind(plan, :obligations, 0) do
        {_, _, %{settings: %{scope: scope}}} -> scope
        _ -> Obligations.resolve([])
      end

    steps =
      for {key, reason, spec} <- plan,
          spec != nil or required?(key, reason),
          step <- objectives(key, spec, scope, opts[:floor]),
          do: step

    extra =
      if opts[:only] in ~w(obligations obligation_tests) and
           not List.keymember?(plan, :obligations, 0),
         do: objectives(:obligations, nil, scope, nil),
         else: []

    %__MODULE__{
      id: :elixir,
      version: "3.0.0",
      steps: steps ++ extra ++ challenges(opts[:reference]),
      obligations: scope
    }
  end

  defp required?(key, reason) do
    key in Standards.keys() and Ladder.gap(key, {reason, nil}, nil, nil) != nil
  end

  defp objectives(:obligations, _, scope, _) do
    [
      %Step{
        id: :obligations,
        dimension: :specification,
        metric: :issues,
        unit: :issues,
        required: Obligations.ids(scope)
      },
      %Step{
        id: :obligation_tests,
        dimension: :conformance,
        metric: :missing,
        unit: :obligations,
        required: Obligations.proof_ids(scope),
        preserve: :passing_cases
      }
    ]
  end

  defp objectives(:coverage, spec, _, floor) do
    threshold = if spec, do: spec.settings.threshold, else: 90

    [
      %Step{id: :tests, dimension: :implementation, metric: :failures, unit: :tests},
      %Step{
        id: :coverage,
        dimension: :implementation,
        metric: :line_percent,
        unit: :percent,
        target: max(floor || 90, threshold),
        direction: :maximize
      }
    ]
  end

  defp objectives(key, _, _, _) when key in [:credo, :plumbline_credo] do
    [
      %Step{
        id: key,
        dimension: :implementation,
        metric: :findings,
        unit: :findings,
        preserve: :no_new_findings
      }
    ]
  end

  defp objectives(key, _, _, _) do
    dimension = if key in [:api, :examples], do: :conformance, else: :implementation
    [%Step{id: key, dimension: dimension, metric: :exit_code, unit: :exit_code}]
  end

  defp challenges(nil), do: []

  defp challenges(reference) do
    [
      %Step{
        id: :defect_detection,
        dimension: :conformance,
        metric: :detected,
        direction: :maximize,
        target: 1,
        unit: :defects,
        required: List.wrap(reference["defect"])
      }
    ]
  end

  @doc "Use the project key for built-ins and the qualified module name for external plugins."
  @spec name(atom()) :: String.t()
  def name(key), do: String.replace_prefix(to_string(key), "Elixir.", "")

  @doc "Evaluate one observation without running a tool or changing the standard."
  @spec assess(Step.t(), Observation.t()) :: map()
  def assess(step, observation) do
    evidence = Observation.evidence(observation)
    value = evidence["metrics"][to_string(step.metric)]
    measurement = Measurement.evaluate(value, rule(step))

    %{
      "id" => name(step.id),
      "dimension" => to_string(step.dimension),
      "metric" => to_string(step.metric),
      "unit" => to_string(step.unit),
      "direction" => to_string(step.direction),
      "target" => step.target,
      "required" => step.required,
      "preserve" => if(step.preserve, do: to_string(step.preserve)),
      "current" => value,
      "gap" => measurement.gap,
      "status" => verdict(step, observation, measurement.status),
      "baseline" => nil,
      "delta" => nil,
      "evidence" => evidence
    }
  end

  defp rule(%{direction: :minimize, target: target}), do: %{max: target}
  defp rule(%{direction: :maximize, target: target}), do: %{min: target}

  defp verdict(step, %{status: :complete, cases: cases}, :met) do
    identities =
      for item <- cases, item["status"] in ~w(pass declared detected) do
        # A shared ExUnit test has a test_id for each binding. Only named
        # scenarios need the case ID instead of the declared obligation ID.
        if step.id == :obligation_tests and item["obligation"] in step.required,
          do: item["obligation"],
          else: item["id"]
      end

    if step.required -- identities == [], do: "pass", else: "unverified"
  end

  defp verdict(_, %{status: :complete}, :drift), do: "fail"

  defp verdict(_, %{status: :partial, cases: cases}, _) do
    if Enum.any?(cases, &(&1["status"] == "fail")), do: "fail", else: "unverified"
  end

  defp verdict(_, _, _), do: "unverified"
end
