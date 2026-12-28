defmodule Plumbline.Standards.Jido do
  @moduledoc """
  Local Jido checks. Set `[:jido]` in
  .plumbline.exs or raise the minimums with `[jido: [coverage: 95, docs: 100, specs: 100]]`.
  """
  alias Plumbline.{Check, Config}
  alias Plumbline.Plugins.{Behavior, Examples}
  alias Plumbline.Plugins.Mix.{Doctor, PlumblineCredo, Test}

  @doc "Build the local standard, including any declared scenarios and numbered lessons."
  @spec checks(keyword()) :: list()
  def checks(opts \\ []) do
    opts =
      Keyword.validate!(opts,
        test_hygiene: false,
        max_cycles: 0,
        coverage: 90,
        docs: 90,
        specs: 90
      )

    unless is_boolean(opts[:test_hygiene]),
      do: raise(ArgumentError, "expected boolean test_hygiene")

    for name <- [:coverage, :docs, :specs] do
      unless is_number(opts[name]) and opts[name] >= 90 and opts[name] <= 100,
        do: raise(ArgumentError, "Jido #{name} must be between 90 and 100 percent")
    end

    reach = if File.regular?(".reach.exs"), do: [:reach], else: []

    hygiene =
      if opts[:test_hygiene], do: Config.bind(PlumblineCredo, test_hygiene: true), else: []

    [:plumbline_default, :unused_deps, {:xref, max_cycles: opts[:max_cycles]}, :credo, :dialyzer] ++
      reach ++ testing(opts) ++ documentation(opts) ++ hygiene
  end

  defp testing(opts) do
    coverage = Test.coverage(opts[:coverage])
    unverified = provided(Test, "behavior.unverified", max: 0, requires: ["test"])

    contracts =
      case Behavior.features() do
        [] -> []
        paths -> Enum.map(Behavior.checks(features: paths), &inferred/1)
      end

    [coverage, :public_api, unverified] ++
      contracts ++ Enum.map(Examples.lessons(), &inferred/1)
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
      ]
  end

  defp inferred(check), do: put_in(check.metadata[:fallback_for], check.fact)

  defp provided(plugin, fact, rule) do
    check = Check.new!(:required, fact, rule)
    %{check | metadata: %{provider: {plugin, []}}}
  end
end
