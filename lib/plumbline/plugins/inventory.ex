defmodule Plumbline.Plugins.Inventory do
  @moduledoc "Check the component map, published usage rules and performance suites."
  @behaviour Plumbline.Plugin
  alias Plumbline.Plugins.Findings

  @impl true
  def check, do: Findings.checks("inventory", ~w(components usage_rules load bench)a)

  @doc false
  def checks(opts) do
    names = Keyword.get(opts, :components, [])

    unless is_list(names) and Enum.all?(names, &(is_binary(&1) and String.trim(&1) != "")),
      do: raise(ArgumentError, "expected component names")

    checks = Findings.select!(__MODULE__, opts, components: [])

    if names != [] and not Enum.any?(checks, &(&1.fact == "inventory.components")),
      do: raise(ArgumentError, "select :components to require named components")

    checks
  end

  @impl true
  def observe(keys, opts) do
    Findings.collect(keys, "project inventory", fn
      "inventory.components" -> components(Keyword.get(opts, :components, []))
      "inventory.usage_rules" -> usage()
      "inventory.load" -> suite(:load)
      "inventory.bench" -> suite(:bench)
    end)
  end

  @doc false
  def links, do: parse_links(component_section())

  defp component_section do
    readme =
      Regex.replace(~r/^ {0,3}(`{3,}|~{3,})[^\n]*\n.*?^ {0,3}\1\h*\r?$/ms, read("README.md"), "")

    case Regex.run(~r/^##\h+Components\h*\r?$(.*?)(?=^##?\h|\z)/ims, readme) do
      [_, section] -> section
      nil -> ""
    end
  end

  defp parse_links(text) do
    Regex.scan(
      ~r/^\|\h*\[`?([^`\]]+)`?\]\(([^)]+)\)\h*\|\h*([^|\r\n]*)\|/m,
      text,
      capture: :all_but_first
    )
  end

  defp components(required) do
    source = "README.md under ## Components"
    rows = links()
    names = Enum.map(rows, &hd/1)
    missing = for name <- Enum.uniq(required) -- names, do: "Add #{name} to #{source}."

    duplicates =
      for {name, count} <- Enum.frequencies(names),
          count > 1,
          do: "Remove the duplicate #{name} in #{source}."

    invalid =
      for [name, path, owner] <- rows,
          String.trim(owner) == "" or not page?(path) or String.trim(read(path)) == "",
          do: "Check the owner and linked page #{path} for #{name} in #{source}."

    cond do
      rows != [] ->
        missing ++ duplicates ++ invalid

      File.regular?("components.md") ->
        ["Move components.md into a README ## Components section."]

      true ->
        ["Add a table of component links and owners under ## Components in README.md."]
    end
  end

  @doc false
  def page?(path),
    do:
      Path.type(path) == :relative and ".." not in Path.split(path) and
        Path.extname(path) == ".md"

  defp usage do
    path = "usage-rules.md"
    text = read(path)
    package = Mix.Project.config()[:package] || []
    # Hex's default file list does not include usage-rules.md.
    listed = Enum.any?(package[:files] || [], &(path in Path.wildcard(&1)))
    excluded = Enum.any?(package[:exclude_patterns] || [], &(path =~ &1))

    for {false, message} <- [
          {Regex.match?(~r/^#\h+\S/m, text), "Add a title to #{path}."},
          {Regex.match?(~r/^##\h+\S[^\n]*\n(?:\h*\n)*\h*[^#\s]/m, text),
           "Write a section in #{path}."},
          {listed and not excluded, "Include #{path} in package files in mix.exs."}
        ],
        do: message
  end

  defp suite(tag) do
    script =
      tag == :bench and
        Enum.any?(Path.wildcard("test/bench/**/*_bench.exs"), fn file ->
          case Code.string_to_quoted(read(file)) do
            {:ok, {:__block__, _, []}} -> false
            {:ok, _} -> true
            _ -> false
          end
        end)

    tests = Enum.any?(Path.wildcard("test/perf/**/*_test.exs"), &tagged?(&1, tag))
    if script or tests, do: [], else: ["Add a test tagged :#{tag} under test/perf/."]
  end

  defp tagged?(file, tag) do
    case Code.string_to_quoted(read(file)) do
      {:ok, ast} -> tag in suite_tags(ast, %{})
      {:error, _} -> false
    end
  end

  # Attributes belong to a module, describe block or the next test. A single
  # case carrying both performance tags cannot establish two distinct suites.
  defp suite_tags(block, inherited) do
    nodes =
      case block do
        {:__block__, _, entries} -> entries
        node -> [node]
      end

    {_, _, found} = Enum.reduce(nodes, {inherited, %{}, []}, &tags/2)
    found
  end

  defp tags({:@, _, [{kind, _, [value]}]}, {common, pending, found})
       when kind in [:moduletag, :describetag, :tag] do
    opts = if is_atom(value), do: [{value, true}], else: value

    flags =
      if Keyword.keyword?(opts), do: opts |> Keyword.take([:load, :bench]) |> Map.new(), else: %{}

    if kind == :tag,
      do: {common, Map.merge(pending, flags), found},
      else: {Map.merge(common, flags), pending, found}
  end

  defp tags({kind, _, [_, [do: block]]}, {common, pending, found})
       when kind in [:describe, :defmodule] do
    scope = if kind == :describe, do: common, else: %{}
    {common, pending, suite_tags(block, scope) ++ found}
  end

  defp tags({:test, _, [_, _ | _]}, {common, pending, found}) do
    case for({tag, true} <- Map.merge(common, pending), do: tag) do
      [one] -> {common, %{}, [one | found]}
      _ -> {common, %{}, found}
    end
  end

  defp tags(_, state), do: state

  defp read(path), do: if(File.regular?(path), do: File.read!(path), else: "")
end
