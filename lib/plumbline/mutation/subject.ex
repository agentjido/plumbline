defmodule Plumbline.Mutation.Subject do
  @moduledoc """
  Select the code and passing tests for each declaration. A Markdown page
  keeps its component name. A local requirement uses its complete ID.
  """

  alias Plumbline.Contract.Observation
  alias Plumbline.Plugins.Obligations

  @doc "Build one worker request per component. Do not infer contract tests from filenames."
  @spec select!(Obligations.t(), Observation.t(), [String.t()], keyword()) :: [map()]
  def select!(scope, %Observation{status: :complete, findings: [], cases: cases}, names, opts) do
    entries = Obligations.entries(scope)
    groups = Enum.group_by(entries, &component/1)
    available = Enum.sort(Map.keys(groups))
    selected = if names == [], do: available, else: Enum.uniq(names)

    if selected == [] or selected -- available != [],
      do:
        Mix.raise(
          "Select a declared obligation or component. Available groups are #{Enum.join(available, ", ")}."
        )

    check_options!(selected, opts)

    for name <- selected, do: request(name, groups[name], cases, opts)
  end

  def select!(_, _, _, _),
    do:
      Mix.raise(
        "Fix the declarations and passing proofs with mix plumbline --only obligations first."
      )

  defp check_options!(selected, opts) do
    if length(selected) != 1 and (opts[:only] || opts[:module] || opts[:caller] || opts[:control]),
      do: Mix.raise("Select one group for --only, --module, --caller or --control.")

    if opts[:control] && opts[:macros],
      do: Mix.raise("Use --control without --macros.")
  end

  defp component(%{path: "test/plumbline/" <> _, id: id}), do: id

  defp component(%{path: path}) do
    path
    |> Path.relative_to("test/contracts")
    |> String.replace_suffix(".obligations.md", "")
    |> String.replace("/", ".")
  end

  defp request(component, entries, cases, opts) do
    ids = Enum.map(entries, & &1.id)
    files = Enum.uniq(Enum.map(entries, & &1.path))
    modules = Enum.flat_map(entries, & &1.modules)
    overrides = Keyword.get_values(opts, :module)
    selected = if overrides == [], do: modules, else: overrides

    unless Regex.match?(~r/^[A-Za-z0-9_][A-Za-z0-9_.-]*\z/, component) and length(files) == 1,
      do: Mix.raise("Expected one unambiguous component name for #{inspect(files)}.")

    if selected == [] do
      Mix.raise(
        "Specify --module for #{component}. Check the tagged test, then run mix plumbline.challenge #{component} --module MODULE."
      )
    end

    tests = tests!(cases, ids, component)

    %{
      "component" => component,
      "modules" => Enum.uniq(selected),
      "ids" => ids,
      "tests" => tests,
      "controls" => controls!(opts, tests),
      "reviews" => reviews(hd(files), component),
      "seed" => Keyword.get(opts, :seed, 0),
      "timeout_ms" => Keyword.get(opts, :timeout, 3000),
      "macros" => Keyword.get(opts, :macros, false),
      "callers" => Keyword.get_values(opts, :caller),
      "only" =>
        Keyword.get_values(opts, :only) |> Enum.flat_map(&String.split(&1, ",")) |> Enum.uniq(),
      "limited" => overrides != [] or Keyword.has_key?(opts, :only)
    }
  end

  defp controls!(opts, tests) do
    proofs = for {_, test} <- tests, do: test["file"]
    files = Keyword.get_values(opts, :control) |> Enum.uniq() |> Enum.sort()

    for file <- files do
      with {:ok, "test/" <> _ = ^file} <- Path.safe_relative(file),
           true <- String.ends_with?(file, "_test.exs") and File.regular?(file),
           false <- file in proofs do
        file
      else
        _ ->
          Mix.raise("Use a separate local test/**/*_test.exs file for --control. Check #{file}.")
      end
    end
  end

  defp tests!(cases, ids, component) do
    tests =
      for row <- cases,
          row["obligation"] in ids,
          test <- [row | Map.get(row, "additional", [])],
          do: Map.put(test, "obligation", row["obligation"])

    if ids -- Enum.map(tests, & &1["obligation"]) != [] or
         not Enum.all?(tests, &passing?/1),
       do: Mix.raise("No clean test baseline for #{component}.")

    tests |> Enum.group_by(&(&1["test_id"] || &1["id"])) |> Map.new(&proof/1)
  end

  defp passing?(%{"status" => "pass"} = test) do
    id = test["test_id"] || test["id"]
    is_binary(id) and id != ""
  end

  defp passing?(_), do: false

  defp proof({id, [first | _] = tests}) do
    {id,
     %{
       "file" => first["file"],
       "line" => first["line"],
       "obligations" => Enum.map(tests, & &1["obligation"]) |> Enum.sort()
     }}
  end

  defp reviews("test/plumbline/" <> _, component),
    do: "test/plumbline/#{component}.survivors.json"

  defp reviews(path, _), do: String.replace_suffix(path, ".obligations.md", ".survivors.json")
end
