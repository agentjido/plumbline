defmodule Plumbline.Plugins.Inventory do
  @moduledoc "Select required components, package usage rules and performance test inventories."
  @behaviour Plumbline.Plugin

  alias Plumbline.Contract.{Context, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    settings = settings(opts)
    {:ok, %{Spec.command(command(settings)) | inputs: pages(), settings: settings}}
  end

  @doc "Track linked pages literally, including paths that contain glob characters."
  @spec pages() :: [Spec.input()]
  def pages, do: for([_, path, _] <- component_rows(), local_page?(path), do: {:path, path})

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts \\ []), do: command(settings(opts))

  defp settings(opts) do
    settings =
      Keyword.validate!(opts,
        components: [],
        covenants: [],
        usage_rules: false,
        load: false,
        bench: false
      )

    for key <- [:components, :covenants],
        not names?(settings[key]),
        do: Mix.raise("Expected a list of names for #{key}.")

    for key <- [:usage_rules, :load, :bench],
        not is_boolean(settings[key]),
        do: Mix.raise("Expected a boolean for #{key}.")

    Map.new(settings, fn {key, value} -> {Atom.to_string(key), value} end)
  end

  @doc "Check that each required name is a nonempty string."
  @spec names?(term()) :: boolean()
  def names?(ids), do: is_list(ids) and Enum.all?(ids, &(is_binary(&1) and String.trim(&1) != ""))

  defp command(settings) do
    {["plumbline.inventory", JSON.encode!(settings)],
     "component map, usage rules and performance suites"}
  end

  @doc "Check selected inventories against the current folder and explicit package file list."
  @spec assess(map(), [String.t()] | nil) :: [String.t()]
  def assess(settings, files) do
    ids = Map.get(settings, "components", [])
    required = Map.get(settings, "covenants", [])

    checks = [
      {required != [], fn -> covenants(required) end},
      {ids != [] or File.regular?("components.md"), fn -> components(ids) end},
      {settings["usage_rules"] || File.regular?("usage-rules.md"), fn -> usage(files) end},
      {settings["load"], fn -> suite("load") end},
      {settings["bench"], fn -> suite("bench") end}
    ]

    case for({enabled, run} <- checks, enabled, do: run.()) do
      [] -> ["inventory no component map, usage rules or selected performance suite"]
      results -> results |> List.flatten() |> Enum.sort()
    end
  end

  @doc "Check only the component map and its required names."
  @spec components([String.t()]) :: [String.t()]
  def components(ids) do
    rows = component_rows()
    names = Enum.map(rows, &hd/1)
    missing = for id <- Enum.uniq(ids) -- names, do: "component_missing #{id}"
    duplicates = for {id, n} <- Enum.frequencies(names), n > 1, do: "component_duplicate #{id}"

    invalid =
      for [id, path, owner] <- rows,
          String.trim(owner) == "" or not populated_page?(path),
          do: "component_entry #{id} check ownership and #{path}"

    if rows == [],
      do: ["component_map missing or empty components.md"],
      else: missing ++ duplicates ++ invalid
  end

  defp component_rows do
    Regex.scan(
      ~r/^\|\s*\[`?([^`\]]+)`?\]\(([^)]+)\)\s*\|\s*([^|]*)\|/m,
      read("components.md"),
      capture: :all_but_first
    )
  end

  defp populated_page?(path) do
    local_page?(path) and File.regular?(path) and String.trim(read(path)) != ""
  end

  defp local_page?(path) do
    String.ends_with?(path, ".md") and Path.type(path) == :relative and
      ".." not in Path.split(path)
  end

  # Two spaces continue a field, unless the next line starts another field.
  @value ~S"\S[^\r\n]*(?:\R[ \t]{2,}(?![-*+]\h+\*\*[a-z_]+:\*\*)\S[^\r\n]*)*"
  @must ~r/^- \*\*must:\*\*\h+(#{@value})/m
  @scope ~r/^\h*[-*+]\h+\*\*scope:\*\*\h*(#{@value})/m

  defp contracts do
    for path <- Path.wildcard("test/contracts/**/*.obligations.md"), do: {path, read(path)}
  end

  # Inventory asks for a record per module. The independent step also needs
  # a statement and a passing test for each ID.
  defp covenants(required) do
    owners =
      for {_, text} <- contracts(),
          Regex.match?(~r/^###\h+\S/m, text),
          Regex.match?(@must, text),
          [_, modules] <- Regex.scan(~r/\A---\Rmodules:\R((?:\h+-\h+[^\r\n]+\R)+)/, text),
          line <- String.split(modules, "\n", trim: true),
          do: String.replace_prefix(String.trim(line), "- ", "")

    for id <- Enum.uniq(required) -- owners, do: "covenant_missing #{id}"
  end

  @type covenant :: %{path: Path.t(), boundary: String.t() | nil, must: String.t() | nil}

  @doc "Return the contract test directories, declarations by ID and any issues."
  @spec obligations([String.t()]) :: {[Path.t()], %{String.t() => covenant()}, [String.t()]}
  def obligations(ids) do
    files = contracts()
    {groups, issues} = Enum.unzip(Enum.map(files, &obligations_in/1))
    entries = List.flatten(groups)
    names = Enum.map(entries, &elem(&1, 0))
    missing = for id <- Enum.uniq(ids) -- names, do: "test/contracts missing obligation #{id}"
    duplicates = for {id, n} <- Enum.frequencies(names), n > 1, do: "duplicate obligation #{id}"
    dirs = if files == [], do: [], else: ["test/contracts"]
    {dirs, Map.new(entries), missing ++ duplicates ++ List.flatten(issues)}
  end

  defp obligations_in({path, text}) do
    header = ~r/\A---\Rmodules:\R(?:\h+-\h+\S+\h*\R)+---(?:\R|\z)/

    sections =
      Regex.scan(~r/^###\h+(\S+)(.*?)(?=^[#]{1,3}\h|\z)/ms, text, capture: :all_but_first)

    issues = [
      {Regex.match?(header, text), "#{path} missing opening modules list"},
      {sections != [], "#{path} missing obligation ID"}
    ]

    entries =
      for [id, body] <- sections do
        {id, %{path: path, boundary: boundary(body), must: field(body, @must)}}
      end

    missing = for {id, %{must: nil}} <- entries, do: "#{path} #{id} missing must statement"
    {entries, missing ++ for({false, message} <- issues, do: message)}
  end

  defp field(body, pattern) do
    case Regex.run(pattern, body) do
      [_, value] -> value |> String.trim() |> String.replace(~r/\h*\R\h+/, " ")
      nil -> nil
    end
  end

  defp boundary(body) do
    if value = field(body, @scope), do: String.replace(value, ~r/^`([^`]+)`$/, "\\1")
  end

  @doc "Check only consumer instructions and package inclusion."
  @spec usage([String.t()] | nil) :: [String.t()]
  def usage(files) do
    path = "usage-rules.md"
    text = read(path)
    listed = is_nil(files) or Enum.any?(files, fn pattern -> path in Path.wildcard(pattern) end)

    checks = [
      {Regex.match?(~r/^#\h+\S/m, text), "missing title"},
      {Regex.match?(~r/^##\h+\S[^\n]*\n(?:\h*\n)*\h*[^#\s]/m, text), "missing populated section"},
      {listed, "absent from package files"}
    ]

    for {false, reason} <- checks, do: "#{path} #{reason}"
  end

  defp suite(tag) do
    tests = Path.wildcard("test/perf/**/*_test.exs")

    scripts =
      tag == "bench" and Enum.any?(Path.wildcard("test/bench/**/*_bench.exs"), &script?/1)

    if scripts or Enum.any?(tests, &tagged?(&1, tag)),
      do: [],
      else: ["#{tag} missing performance suite"]
  end

  defp script?(file) do
    case Code.string_to_quoted(read(file)) do
      {:ok, {:__block__, _, []}} -> false
      {:ok, _} -> true
      _ -> false
    end
  end

  defp tagged?(file, tag) do
    case Code.string_to_quoted(read(file)) do
      {:ok, ast} ->
        Enum.any?(Macro.prewalker(ast), fn
          {:@, _, [{attr, _, [value]}]}
          when attr in [:tag, :moduletag, :describetag] and is_atom(value) ->
            Atom.to_string(value) == tag

          _ ->
            false
        end)

      _ ->
        false
    end
  end

  defp read(path) do
    case File.read(path) do
      {:ok, text} -> text
      _ -> ""
    end
  end
end
