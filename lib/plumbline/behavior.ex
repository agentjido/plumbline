defmodule Plumbline.Behavior do
  @moduledoc "Read a package's behavior requirements and identify the files that protect them."

  alias Plumbline.API
  alias Plumbline.Behavior.Feature
  alias Plumbline.Standard.Requirement

  @manifest "test/plumbline/standard.exs"
  @directory "test/plumbline/behavior"
  @fixtures "test/plumbline/fixtures"

  @doc "Detect the local standard even when the manifest or its tests are missing."
  @spec active?() :: boolean()
  def active?,
    do: File.regular?(@manifest) or files() != [] or covers() != [] or additional() != []

  @doc "List separate contract tests that strengthen an existing named case."
  @spec additional() :: [Path.t()]
  def additional,
    do: Enum.filter(files("test/contracts/strength"), &String.ends_with?(&1, "_test.exs"))

  @doc "Locate the test that decided the outcome. Prefer a failed assertion to an incomplete check."
  @spec decisive_test(map()) :: map()
  def decisive_test(%{"primary_status" => "pass", "additional" => tests} = row) do
    Enum.find(tests, &(&1["status"] == "fail")) ||
      Enum.find(tests, row, &(&1["status"] != "pass"))
  end

  def decisive_test(row), do: row

  @doc "Detect feature files even when parsing fails."
  @spec features?() :: boolean()
  def features?, do: Enum.any?(files(), &feature?/1) or covers() != []

  @doc "List features that document existing named cases in the standard."
  @spec covers() :: [Path.t()]
  def covers, do: Enum.filter(files("test/contracts/features"), &feature?/1)

  @doc "Compare declarations, tests and local fixtures with the approved digest."
  @spec contracts(String.t() | nil) :: API.contracts()
  def contracts(accepted) do
    paths = files()

    paths =
      cond do
        File.regular?(@manifest) -> [@manifest | paths ++ files(@fixtures)]
        Enum.any?(paths, &feature?/1) -> paths ++ files(@fixtures)
        true -> paths
      end

    API.contracts(accepted, Enum.map(paths, &{&1, File.read!(&1)}))
  end

  defp feature?(path), do: String.ends_with?(path, ".feature")

  defp files(directory \\ @directory) do
    Path.wildcard(directory <> "/**/*", match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.sort()
  end

  @doc "Read literal project data independently of ExUnit discovery."
  @spec load() :: {[Requirement.t()], [Path.t()], [String.t()]}
  def load do
    {requirements, tests, issues, _sources, _covers} = resolve()
    {requirements, tests, issues}
  end

  @doc "Resolve native declarations and retain the source of each feature."
  @spec resolve() ::
          {[Requirement.t()], [Path.t()], [String.t()], %{String.t() => Path.t()},
           %{String.t() => Requirement.t()}}
  def resolve do
    files = files()
    tests = Enum.filter(files, &String.ends_with?(&1, "_test.exs"))
    features = files |> Enum.filter(&feature?/1) |> Enum.map(&Feature.read/1)
    declared = for {:ok, feature} <- features, do: feature
    errors = for {:error, issue} <- features, do: issue
    sources = Map.new(declared, &{&1.id, &1.boundary})

    {native, issues} =
      cond do
        File.regular?(@manifest) -> read()
        files == [] or features != [] -> {[], []}
        true -> {[], ["Missing #{@manifest} or a .feature declaration in #{@directory}"]}
      end

    {valid, problems} = validate(native ++ declared)
    manifest = Map.new(valid, &{&1.id, &1}) |> Map.drop(Map.keys(sources))
    {covers, diagnostics} = read_covers(manifest)
    {valid, tests, Enum.sort(issues ++ errors ++ problems ++ diagnostics), sources, covers}
  end

  defp read_covers(manifest) do
    Enum.reduce(covers(), {%{}, []}, fn path, {seen, issues} ->
      with {:ok, feature} <- Feature.read(path, "@covers:"),
           :ok <- match_cases(feature, manifest, seen) do
        {Map.put(seen, feature.id, feature), issues}
      else
        {:error, issue} -> {seen, [issue | issues]}
      end
    end)
  end

  defp match_cases(%{id: id, boundary: path, cases: cases}, manifest, seen) do
    cond do
      Map.has_key?(seen, id) ->
        {:error, "#{path} duplicates @covers:#{id} in #{seen[id].boundary}"}

      is_nil(manifest[id]) or is_nil(manifest[id].cases) ->
        {:error, "#{path} needs named cases for #{id} in #{@manifest}"}

      MapSet.new(Map.keys(manifest[id].cases)) != MapSet.new(Map.keys(cases)) ->
        ids = manifest[id].cases |> Map.keys() |> Enum.sort() |> Enum.join(", ")
        {:error, "#{path} must cover exactly these cases for #{id} in #{@manifest}: #{ids}"}

      true ->
        :ok
    end
  end

  defp read do
    quoted = @manifest |> File.read!() |> Code.string_to_quoted!(file: @manifest)

    cond do
      not (is_list(quoted) and quoted != [] and Macro.quoted_literal?(quoted)) ->
        {[], ["#{@manifest} must contain a nonempty literal list of requirements"]}

      Enum.any?(Macro.prewalker(quoted), &repeated_keys?/1) ->
        {[], ["#{@manifest} contains a duplicate field or case name"]}

      true ->
        {entries, _} = Code.eval_quoted(quoted, [], file: @manifest)
        {entries, []}
    end
  rescue
    error -> {[], ["Cannot read #{@manifest} (#{inspect(error.__struct__)})"]}
  end

  # Evaluation would discard the first value of a repeated literal key.
  defp repeated_keys?({:%{}, _, fields}),
    do: length(Enum.uniq_by(fields, &elem(&1, 0))) != length(fields)

  defp repeated_keys?(_), do: false

  defp validate(entries) do
    {valid, issues} = Enum.split_with(entries, &valid?/1)
    invalid = for entry <- issues, do: invalid_entry(entry)
    duplicates = for {id, n} <- Enum.frequencies_by(valid, & &1.id), n > 1, do: id
    unique = Enum.reject(valid, &(&1.id in duplicates))
    errors = for id <- duplicates, do: "duplicate obligation #{id}"
    {Enum.sort_by(unique, & &1.id), invalid ++ errors}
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
