defmodule Plumbline.Tune.Project do
  @moduledoc "Translate Mix plans and case evidence into Tune objectives."
  alias Plumbline.Check
  alias Plumbline.Contract.Observation
  alias Plumbline.Ladder
  alias Plumbline.Plan
  alias Plumbline.Plugins.Obligations
  alias Plumbline.Standard
  alias Plumbline.Standards

  @doc "Project the CI plan into ordered, measurable objectives. No extra policy file is needed."
  @spec for_project(Plan.t(), keyword()) :: map()
  def for_project(plan, opts \\ []) do
    scope = Obligations.for_plan(plan)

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

    %{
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
      step(:obligations, :specification, :issues, :issues, cases: Obligations.ids(scope)),
      step(:obligation_tests, :conformance, :missing, :obligations,
        cases: Obligations.proof_ids(scope),
        preserve: :passing_cases
      )
    ]
  end

  defp objectives(:coverage, spec, _, floor) do
    threshold = if spec, do: spec.settings.threshold, else: 90

    [
      step(:tests, :implementation, :failures, :tests),
      step(:coverage, :implementation, :line_percent, :percent, min: max(floor || 90, threshold))
    ]
  end

  defp objectives(key, _, _, _) when key in [:credo, :plumbline_credo],
    do: [step(key, :implementation, :findings, :findings, preserve: :no_new_findings)]

  defp objectives(key, _, _, _) do
    dimension = if key in [:api, :examples], do: :conformance, else: :implementation
    [step(key, dimension, :exit_code, :exit_code)]
  end

  defp challenges(nil), do: []

  defp challenges(reference) do
    [
      step(:defect_detection, :conformance, :detected, :defects,
        min: 1,
        cases: List.wrap(reference["defect"])
      )
    ]
  end

  defp step(key, dimension, metric, unit, opts \\ []) do
    rule = if opts[:min], do: [min: opts[:min]], else: [max: 0]
    check = Check.new!(name(key), to_string(metric), [unit: to_string(unit)] ++ rule)

    %{
      id: key,
      standard: Standard.new!("elixir", [check]),
      dimension: dimension,
      required_cases: Keyword.get(opts, :cases, []),
      preserve: opts[:preserve]
    }
  end

  @doc "Use the project key for built-ins and the qualified module name for external plugins."
  @spec name(atom()) :: String.t()
  def name(key), do: String.replace_prefix(to_string(key), "Elixir.", "")

  @doc "Evaluate one observation without running a tool or changing the standard."
  @spec assess(map(), Observation.t()) :: map()
  def assess(step, observation) do
    evidence = Observation.evidence(observation)
    [measurement] = Plumbline.assess(step.standard, evidence["metrics"]).results
    rule = measurement.target

    %{
      "id" => name(step.id),
      "dimension" => to_string(step.dimension),
      "metric" => measurement.fact,
      "unit" => measurement.unit,
      "direction" => if(rule[:min], do: "maximize", else: "minimize"),
      "target" => rule[:min] || rule[:max],
      "required" => step.required_cases,
      "preserve" => if(step.preserve, do: to_string(step.preserve)),
      "current" => measurement.actual,
      "gap" => measurement.gap,
      "status" => verdict(step, observation, measurement.status),
      "baseline" => nil,
      "delta" => nil,
      "evidence" => evidence
    }
  end

  defp verdict(step, %{status: :complete, cases: cases}, :met) do
    identities =
      for item <- cases, item["status"] in ~w(pass declared detected) do
        # A shared ExUnit test has a test_id for each binding. Only named
        # scenarios need the case ID instead of the declared obligation ID.
        if step.id == :obligation_tests and item["obligation"] in step.required_cases,
          do: item["obligation"],
          else: item["id"]
      end

    if step.required_cases -- identities == [], do: "pass", else: "unverified"
  end

  defp verdict(_, %{status: :complete}, :drift), do: "fail"

  defp verdict(_, %{status: :partial, cases: cases}, _) do
    if Enum.any?(cases, &(&1["status"] == "fail")), do: "fail", else: "unverified"
  end

  defp verdict(_, _, _), do: "unverified"
end
