defmodule Plumbline.Inventory do
  @moduledoc "Inspect declared package artifacts without running benchmarks or load tests."

  @doc "Check selected inventories against the current folder and explicit package file list."
  @spec check(map(), [String.t()] | nil) :: [String.t()]
  def check(settings, files) do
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

  @doc "Return the local Markdown paths that the component check can read."
  @spec component_pages() :: [Path.t()]
  def component_pages do
    for [_, path, _] <- component_rows(), local_page?(path), do: path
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

  defp covenants(required) do
    owners =
      for path <- Path.wildcard("test/contracts/**/*.obligations.md"),
          text = read(path),
          Regex.match?(~r/^###\h+\S/m, text),
          Regex.match?(~r/^- \*\*must:\*\*\h+\S/m, text),
          [_, modules] <- Regex.scan(~r/\A---\Rmodules:\R((?:\h+-\h+[^\r\n]+\R)+)/, text),
          line <- String.split(modules, "\n", trim: true),
          do: String.replace_prefix(String.trim(line), "- ", "")

    for id <- Enum.uniq(required) -- owners, do: "covenant_missing #{id}"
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
