defmodule Plumbline.Plugins.Behavior do
  @moduledoc false
  alias Plumbline.Plugins.TestSuite

  @doc "Bind reviewed requirement and feature titles to ExUnit tags."
  @spec checks(keyword()) :: [Plumbline.Check.t()]
  def checks(opts) do
    opts = Keyword.validate!(opts, [:features, requirements: []])

    paths = Keyword.get_lazy(opts, :features, &features/0)

    unless names?(paths) and names?(opts[:requirements]),
      do: raise(ArgumentError, "expected lists of feature paths and requirement names")

    named =
      for name <- opts[:requirements] do
        check("requirement", name, %{"requirement" => name}, %{})
      end

    case named ++ Enum.flat_map(paths, &feature!/1) do
      [] ->
        raise ArgumentError, "declare requirements or add .feature files under features/ or test/"

      checks ->
        checks
    end
  end

  @doc "Find local feature files in the standard locations."
  @spec features() :: [Path.t()]
  def features, do: Path.wildcard("{features,test}/**/*.feature")

  @doc "Count named contracts and report any that did not run successfully."
  @spec measure(String.t(), [map()], map()) :: Plumbline.Plugin.reading()
  def measure("behavior.contracts" = key, cases, _) do
    count = Enum.count(cases, &contract?(&1["tags"]))
    {%{key => count}, []}
  end

  def measure("behavior.unverified" = key, cases, checks) do
    # Named selections already give a precise finding for their own failures.
    selected =
      for {"behavior." <> _, check} <- checks,
          do: check.metadata.selection.tags

    missed =
      for row <- cases,
          row["outcome"] != "passed",
          tags = row["tags"],
          contract?(tags),
          not Enum.any?(selected, &(Map.take(tags, Map.keys(&1)) == &1)),
          do: row

    {%{key => length(missed)}, evidence: %{key => %{cases: missed}}}
  end

  defp contract?(tags) do
    names?([tags["requirement"]]) or names?([tags["feature"], tags["scenario"]])
  end

  defp names?(items),
    do: is_list(items) and Enum.all?(items, &(is_binary(&1) and String.trim(&1) != ""))

  @spec slug(String.t()) :: String.t()
  def slug(name),
    do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "_") |> String.trim("_")

  defp check(kind, name, tags, details) when is_binary(name) do
    id = slug(name)
    if id == "", do: raise(ArgumentError, "expected a named behavior contract")
    TestSuite.select("behavior.#{kind}_#{id}", Map.merge(details, %{min: 1, tags: tags}))
  end

  # English Gherkin scenarios are data. Reject unsupported structures instead of
  # silently removing them from the list of requirements.
  defp feature!(path) do
    lines =
      for {raw, n} <- Enum.with_index(File.stream!(path), 1),
          line = String.trim(raw),
          line != "",
          not String.starts_with?(line, ["#", "@"]),
          do: {n, line}

    case lines do
      [{_, "Feature: " <> feature}, {_, "Scenario: " <> _} | _] ->
        lines
        |> tl()
        |> Enum.chunk_while([], &split/2, &{:cont, Enum.reverse(&1), []})
        |> Enum.map(&scenario!(path, String.trim(feature), &1))

      _ ->
        raise ArgumentError, "#{path} needs a Feature and named Scenarios"
    end
  end

  defp split({_, "Scenario: " <> _} = line, [_ | _] = acc), do: {:cont, Enum.reverse(acc), [line]}
  defp split(line, acc), do: {:cont, [line | acc]}

  defp scenario!(path, title, [{line, "Scenario: " <> name} | body]) do
    name = String.trim(name)
    steps = Enum.map(body, &elem(&1, 1))

    order =
      steps |> Enum.map(&hd(String.split(&1, " ", parts: 2))) |> Enum.reject(&(&1 in ~w(And But)))

    unless title != "" and name != "" and match?(["Given " <> _ | _], steps) and
             order == ~w(Given When Then) and
             Enum.all?(steps, &Regex.match?(~r/^(Given|When|Then|And|But) +\S/, &1)) do
      raise ArgumentError, "#{path}:#{line} expected a named scenario with Given, When and Then"
    end

    check("scenario", "#{title}_#{name}", %{"feature" => title, "scenario" => name}, %{
      feature: path,
      line: line,
      steps: steps
    })
  end
end
