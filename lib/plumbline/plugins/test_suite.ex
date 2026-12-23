defmodule Plumbline.Plugins.TestSuite do
  @moduledoc false
  alias Plumbline.Check
  alias Plumbline.Plugins.Mix.Test

  @doc "Build one test selection per name."
  @spec checks(keyword()) :: [Plumbline.Check.t()]
  def checks([]), do: raise(ArgumentError, "supply named test suites")

  def checks(opts) do
    for {name, selection} <- opts do
      fields =
        Keyword.validate!(selection, [
          :file,
          :files,
          :tag,
          :scenario,
          :scenarios,
          :tags,
          min: 1,
          include: []
        ])

      tags = Map.new(fields[:tags] || [], fn {k, v} -> {to_string(k), v} end)
      tags = if fields[:tag], do: Map.put(tags, to_string(fields[:tag]), true), else: tags
      tags = if fields[:scenario], do: Map.put(tags, "scenario", fields[:scenario]), else: tags
      files = files!(fields)
      include = fields[:include]

      unless is_list(include) and Enum.all?(include, &valid_tag?/1),
        do: raise(ArgumentError, "expected tag names in :include for #{name}")

      selection = %{tags: tags, min: fields[:min], include: Enum.map(include, &to_string/1)}
      selection = Map.merge(selection, files)
      select("test_suite.#{name}", scenarios!(selection, fields))
    end
  end

  defp scenarios!(selection, fields) do
    case Keyword.fetch(fields, :scenarios) do
      :error ->
        selection

      {:ok, limits} ->
        unless selection.tags == %{} and (selection[:file] || selection[:files]) != nil and
                 is_map(limits) and map_size(limits) > 0 and Enum.all?(limits, &valid_limit?/1),
               do:
                 raise(
                   ArgumentError,
                   "use :scenarios with whole files and a map of names to positive minimums"
                 )

        Map.put(selection, :scenarios, limits)
    end
  end

  defp valid_limit?({name, min}), do: scenario?(name) and is_integer(min) and min > 0
  defp scenario?(name), do: is_binary(name) and name != "" and String.trim(name) == name

  defp valid_tag?(tag) when is_binary(tag) or is_atom(tag),
    do: tag not in [nil, false, true] and Regex.match?(~r/\A[a-zA-Z_]\w*\z/, to_string(tag))

  defp valid_tag?(_), do: false

  defp files!(fields) do
    case {fields[:file], fields[:files]} do
      {file, nil} ->
        %{file: file}

      {nil, [_ | _] = files} ->
        unless files == Enum.uniq(files) and
                 Enum.all?(files, &(is_binary(&1) and String.trim(&1) != "")),
               do: raise(ArgumentError, "expected distinct test file paths")

        %{files: files}

      _ ->
        raise ArgumentError, "select :file or a nonempty list of :files"
    end
  end

  @doc "Use the shared test provider for a requirement with a positive minimum."
  @spec select(String.t(), map()) :: Plumbline.Check.t()
  def select(key, %{min: min, tags: tags} = selection) do
    file = selection[:file]

    unless is_integer(min) and min > 0 and (is_nil(file) or (is_binary(file) and file != "")) and
             (file != nil or map_size(tags) > 0 or is_list(selection[:files])),
           do:
             raise(ArgumentError, "select a file or tags and a positive passing count for #{key}")

    check = Check.new!(:required, key, equals: true, requires: ["test"])
    %{check | metadata: %{provider: {Test, []}, selection: selection}}
  end

  @doc "Require all selected tests to pass and every requested file to contribute."
  @spec measure(Plumbline.Check.t(), [map()]) :: Plumbline.Plugin.reading()
  def measure(%{fact: key, metadata: %{selection: selection}}, cases) do
    rows = Enum.filter(cases, &matches?(&1, selection))
    counts = Enum.frequencies_by(rows, & &1["outcome"])
    passed = Map.get(counts, "passed", 0)
    per_file = Enum.frequencies_by(rows, & &1["file"])

    missing =
      for file <- Map.get(selection, :files, []),
          Map.get(per_file, file, 0) < selection.min,
          do: file

    gaps = scenario_gaps(selection, rows)
    valid = passed >= selection.min and passed == length(rows) and missing == [] and gaps == []

    info = %{
      selection: selection,
      outcomes: counts,
      passed: passed,
      cases: rows,
      missing: missing,
      scenario_gaps: gaps
    }

    {%{key => valid}, evidence: %{key => info}}
  end

  defp scenario_gaps(%{scenarios: limits} = selection, rows) do
    untagged =
      for row <- rows,
          not scenario?(row["tags"]["scenario"]),
          do: "Add a named @tag scenario at #{row["file"]}:#{row["line"]}."

    counts =
      for row <- rows, row["outcome"] == "passed", do: {row["file"], row["tags"]["scenario"]}

    counts = Enum.frequencies(counts)

    missing =
      for file <- selection[:files] || [selection.file],
          {name, min} <- Enum.sort(limits),
          actual = Map.get(counts, {file, name}, 0),
          actual < min,
          do:
            "Run at least #{min} passing tests for scenario #{inspect(name)} in #{file}. Found #{actual}."

    untagged ++ missing
  end

  defp scenario_gaps(_, _), do: []

  defp matches?(row, selection) do
    file = selection[:file]

    (is_nil(file) or file == row["file"]) and
      (is_nil(selection[:files]) or row["file"] in selection.files) and
      Enum.all?(selection.tags, fn {k, v} -> Map.fetch(row["tags"], k) == {:ok, v} end)
  end

  @doc "Point to the missing file or the first case that did not pass."
  @spec step(map()) :: String.t()
  def step(%{scenario_gaps: [first | _]}), do: first

  def step(%{missing: [file | _], selection: selection}),
    do: "Run mix test #{file} and verify at least #{selection.min} matching cases in this file."

  def step(%{selection: %{lesson: dir}, cases: []}),
    do: "Add an executable test under test/#{dir}."

  def step(%{selection: filter, cases: rows, passed: n}) do
    case Enum.find(rows, &(&1["outcome"] != "passed")) do
      nil ->
        "Run at least #{filter.min} passing tests for #{filter[:file] || inspect(filter.tags)}. Found #{n}."

      row ->
        "Check the #{row["outcome"]} test at #{row["file"]}:#{row["line"]}. Run every selected case."
    end
  end
end
