defmodule Plumbline.Standards.Jido do
  @moduledoc """
  Local Jido requirements and improvement goals. Set `[:jido]` in
  .plumbline.exs or raise the minimums with `[jido: [coverage: 95, docs: 100, specs: 100]]`.
  """
  alias Plumbline.{Check, Config}
  alias Plumbline.Plugins.{Behavior, Examples, Inventory, Mutation}
  alias Plumbline.Plugins.Mix.{Doctor, ExDNA, PlumblineCredo, Reach, Test}

  @doc "Build the local standard, including any declared scenarios and numbered lessons."
  @spec checks(keyword()) :: list()
  def checks(opts \\ []) do
    opts = Keyword.validate!(opts, max_cycles: 0, coverage: 90, docs: 90, specs: 90)

    for name <- [:coverage, :docs, :specs] do
      unless is_number(opts[name]) and opts[name] >= 90 and opts[name] <= 100,
        do: raise(ArgumentError, "Jido #{name} must be between 90 and 100 percent")
    end

    build(opts) ++ quality() ++ testing(opts) ++ documentation(opts) ++ advanced()
  end

  defp build(opts) do
    [:plumbline_default, :unused_deps, {:xref, max_cycles: opts[:max_cycles]}]
  end

  defp quality do
    [reach] = Config.bind(Reach)
    reach = if File.regular?(".reach.exs"), do: reach, else: goal(reach)
    [:credo, :dialyzer, reach]
  end

  defp testing(opts) do
    coverage = Test.coverage(opts[:coverage])
    unverified = provided(Test, "behavior.unverified", max: 0, requires: ["test"])

    contracts =
      case Behavior.features() do
        [] -> [goal(provided(Test, "behavior.contracts", min: 1, requires: ["test"]))]
        paths -> Enum.map(Behavior.checks(features: paths), &inferred/1)
      end

    [coverage, :public_api, unverified] ++
      contracts ++ Enum.map(Examples.lessons(), &inferred/1) ++ targets([coverage], 95)
  end

  defp documentation(opts) do
    doctor =
      Enum.map(Config.bind(Doctor), fn
        %{fact: "doctor.function_docs"} = check -> %{check | rule: %{min: opts[:docs]}}
        %{fact: "doctor.specs"} = check -> %{check | rule: %{min: opts[:specs]}}
        check -> check
      end)

    doctor ++
      [
        {:package_rules, only: [:module_groups, :guides, :navigation, :examples]},
        {:inventory, only: [:usage_rules]}
      ] ++ targets(doctor, 100)
  end

  defp advanced do
    opts = Mutation.options!([])
    targets = provided(Mutation, "mutation.targets", [min: 1], opts)

    review =
      provided(
        Mutation,
        "mutation.unreviewed",
        [max: 0, requires: ["goals.mutation.targets"]],
        opts
      )

    [
      Config.bind(PlumblineCredo),
      Config.bind(ExDNA),
      Inventory.checks(only: [:components, :load, :bench]),
      [targets, inferred(review, "mutation.survivors")]
    ]
    |> Enum.concat()
    |> Enum.map(&goal/1)
  end

  defp inferred(check), do: inferred(check, check.fact)
  defp inferred(check, fact), do: put_in(check.metadata[:fallback_for], fact)

  defp provided(plugin, fact, rule, opts \\ []) do
    check = Check.new!(:required, fact, rule)
    %{check | metadata: %{provider: {plugin, opts}}}
  end

  defp targets(checks, threshold) do
    for check <- checks, check.rule.min < threshold, do: goal(%{check | rule: %{min: threshold}})
  end

  defp goal(check), do: %{check | id: "goals." <> check.id, required: false}
end
