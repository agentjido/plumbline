defmodule Plumbline.Behavior do
  @moduledoc "Read a package's behavior requirements and identify the files that protect them."

  alias Plumbline.API
  alias Plumbline.Standard.Requirement

  @manifest "test/plumbline/standard.exs"
  @directory "test/plumbline/behavior"
  @fixtures "test/plumbline/fixtures"

  @doc "Detect the local standard even when the manifest or its tests are missing."
  @spec active?() :: boolean()
  def active?, do: File.regular?(@manifest) or files() != []

  @doc "Compare declarations, tests and local fixtures with the approved digest."
  @spec contracts(String.t() | nil) :: API.contracts()
  def contracts(accepted) do
    paths =
      if File.regular?(@manifest),
        do: [@manifest | files() ++ files(@fixtures)],
        else: files()

    API.contracts(accepted, Enum.map(paths, &{&1, File.read!(&1)}))
  end

  defp files(directory \\ @directory) do
    Path.wildcard(directory <> "/**/*", match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.sort()
  end

  @doc "Read literal project data independently of ExUnit discovery."
  @spec load() :: {[Requirement.t()], [Path.t()], [String.t()]}
  def load do
    files = files()
    tests = Enum.filter(files, &String.ends_with?(&1, "_test.exs"))

    cond do
      File.regular?(@manifest) -> read(tests)
      files == [] -> {[], [], []}
      true -> {[], tests, ["Missing #{@manifest}"]}
    end
  end

  defp read(tests) do
    quoted = @manifest |> File.read!() |> Code.string_to_quoted!(file: @manifest)

    cond do
      not (is_list(quoted) and quoted != [] and Macro.quoted_literal?(quoted)) ->
        {[], tests, ["#{@manifest} must contain a nonempty literal list of requirements"]}

      Enum.any?(Macro.prewalker(quoted), &repeated_keys?/1) ->
        {[], tests, ["#{@manifest} contains a duplicate field or case name"]}

      true ->
        {entries, _} = Code.eval_quoted(quoted, [], file: @manifest)
        validate(entries, tests)
    end
  rescue
    error -> {[], tests, ["Cannot read #{@manifest} (#{inspect(error.__struct__)})"]}
  end

  # Evaluation would discard the first value of a repeated literal key.
  defp repeated_keys?({:%{}, _, fields}),
    do: length(Enum.uniq_by(fields, &elem(&1, 0))) != length(fields)

  defp repeated_keys?(_), do: false

  defp validate(entries, tests) do
    {valid, issues} = Enum.split_with(entries, &valid?/1)
    invalid = for entry <- issues, do: invalid_entry(entry)
    duplicates = for {id, n} <- Enum.frequencies_by(valid, & &1.id), n > 1, do: id
    unique = Enum.reject(valid, &(&1.id in duplicates))
    errors = for id <- duplicates, do: "duplicate obligation #{id}"
    {Enum.sort_by(unique, & &1.id), tests, Enum.sort(invalid ++ errors)}
  end

  defp valid?(%Requirement{id: id, boundary: boundary, must: must, cases: cases}) do
    name?(id) and text?(boundary) and text?(must) and cases?(cases)
  end

  defp valid?(_), do: false

  defp cases?(nil), do: true

  defp cases?(cases) do
    is_map(cases) and map_size(cases) > 0 and
      Enum.all?(cases, fn {name, expected} -> name?(name) and text?(expected) end)
  end

  defp text?(value), do: is_binary(value) and String.valid?(value) and String.trim(value) != ""

  defp name?(value),
    do: text?(value) and value == String.trim(value) and not String.contains?(value, "/")

  defp invalid_entry(%Requirement{id: id}) do
    "#{@manifest} #{inspect(id)} needs an ID, boundary, must and a result for each named case"
  end

  defp invalid_entry(_), do: "#{@manifest} expected a Plumbline.Standard.Requirement"
end
