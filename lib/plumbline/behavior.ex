defmodule Plumbline.Behavior do
  @moduledoc "Read a package's behavior requirements and identify the files that protect them."

  alias Plumbline.API
  alias Plumbline.Behavior.Feature
  alias Plumbline.Standard.{Exclusion, Requirement}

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

  @type resolution ::
          {[Requirement.t()], [Path.t()], [String.t()], %{String.t() => Path.t()},
           %{String.t() => Requirement.t()}}

  @doc "Resolve native requirements and retain the source of each feature."
  @spec resolve() :: resolution()
  def resolve, do: elem(declarations(), 0)

  @doc "Validate all IDs together. Keep exclusions separate from test obligations."
  @spec declarations() :: {resolution(), [Exclusion.t()]}
  def declarations do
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
    {requirements, exclusions} = Enum.split_with(valid, &is_struct(&1, Requirement))
    manifest = Map.new(requirements, &{&1.id, &1}) |> Map.drop(Map.keys(sources))
    {covers, diagnostics} = read_covers(manifest)
    issues = Enum.sort(issues ++ errors ++ problems ++ diagnostics)
    {{requirements, tests, issues, sources, covers}, exclusions}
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
        {[], ["#{@manifest} must contain a nonempty literal list of requirements or exclusions"]}

      issue = Enum.find_value(Macro.prewalker(quoted), &field_issue/1) ->
        {[], ["#{@manifest} #{issue}"]}

      true ->
        {entries, _} = Code.eval_quoted(quoted, [], file: @manifest)
        {entries, []}
    end
  rescue
    error -> {[], ["Cannot read #{@manifest} (#{inspect(error.__struct__)})"]}
  end

  # Check before evaluation. A map with __struct__ can bypass enforced keys.
  defp field_issue({:%{}, _, fields}) do
    cond do
      List.keymember?(fields, :__struct__, 0) ->
        "must use a struct literal instead of __struct__"

      length(Enum.uniq_by(fields, &elem(&1, 0))) != length(fields) ->
        "contains a duplicate field or case name"

      true ->
        nil
    end
  end

  defp field_issue(_), do: nil

  defp validate(entries) do
    {valid, issues} = Enum.split_with(entries, &valid?/1)
    invalid = for entry <- issues, do: invalid_entry(entry)
    duplicates = for {id, n} <- Enum.frequencies_by(valid, & &1.id), n > 1, do: id
    unique = Enum.reject(valid, &(&1.id in duplicates))
    errors = for id <- duplicates, do: "duplicate obligation #{id}"
    {Enum.sort_by(unique, & &1.id), invalid ++ errors}
  end

  defp valid?(%Requirement{must_not: nil} = r) do
    name?(r.id) and text?(r.boundary) and text?(r.must) and
      (is_nil(r.reason) or text?(r.reason)) and (is_nil(r.cases) or cases?(r.cases, &name?/1))
  end

  defp valid?(%Requirement{must: nil} = r) do
    Feature.valid_id?(r.id) and text?(r.boundary) and text?(r.must_not) and text?(r.reason) and
      cases?(r.cases, &Feature.valid_id?/1)
  end

  defp valid?(%Exclusion{} = e) do
    Feature.valid_id?(e.id) and text?(e.capability) and text?(e.reason) and check?(e.check)
  end

  defp valid?(_), do: false

  defp check?(nil), do: true

  defp check?({:direct_dependency, app}) when is_atom(app) and app not in [nil, true, false],
    do: Regex.match?(~r/\A[a-z][a-z0-9_]*\z/, Atom.to_string(app))

  defp check?(_), do: false

  defp cases?(cases, valid_name?) do
    is_map(cases) and not is_struct(cases) and map_size(cases) > 0 and
      Enum.all?(cases, fn {name, expected} -> valid_name?.(name) and text?(expected) end)
  end

  defp text?(value), do: is_binary(value) and String.valid?(value) and String.trim(value) != ""

  defp name?(value),
    do: text?(value) and value == String.trim(value) and not String.contains?(value, "/")

  defp invalid_entry(%Requirement{id: id}) do
    "#{@manifest} #{inspect(id)} needs an ID, boundary, exactly one of must or must_not " <>
      "and a result for each named case. A must_not rule needs a reason and named cases."
  end

  defp invalid_entry(%Exclusion{id: id}) do
    "#{@manifest} exclusion #{inspect(id)} needs an ID, capability and reason. " <>
      "Use {:direct_dependency, :app} for an optional check."
  end

  defp invalid_entry(_),
    do: "#{@manifest} expected a Plumbline.Standard.Requirement or Plumbline.Standard.Exclusion"
end
