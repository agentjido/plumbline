defmodule Plumbline.Plugins.PackageRules do
  @moduledoc "Check ExDoc navigation, examples and numbered lessons without executing examples."
  @behaviour Plumbline.Plugin
  alias Plumbline.Plugins.{Findings, PackageScope}

  @impl true
  def check do
    [groups | files] =
      Findings.checks("package_rules", ~w(module_groups guides navigation examples lessons)a)

    [%{groups | requires: ["compile"]} | files]
  end

  @doc false
  def checks(opts), do: Findings.select!(__MODULE__, opts)

  @impl true
  def observe(keys, _) do
    Findings.collect(keys, "mix.exs", fn
      "package_rules.module_groups" -> groups(docs())
      "package_rules.guides" -> guides(docs(), :files)
      "package_rules.navigation" -> guides(docs(), :navigation)
      "package_rules.examples" -> examples()
      "package_rules.lessons" -> lessons()
    end)
  end

  defp docs do
    config = Mix.Project.config()[:docs] || []
    if is_function(config, 0), do: config.(), else: config
  end

  defp groups(docs) do
    if Mix.Project.umbrella?(),
      do: raise(ArgumentError, "Check ExDoc module groups in each umbrella app.")

    paths = Path.wildcard(Path.join(Mix.Project.compile_path(), "Elixir.*.beam"))

    if paths == [],
      do: raise(ArgumentError, "Run mix compile before checking ExDoc module groups.")

    filter = filter_modules(docs[:filter_modules])

    items =
      paths
      |> PackageScope.select!(&source!/1)
      |> Enum.flat_map(&visible_module(&1, filter))

    membership(items, docs, :groups_for_modules)
  end

  defp source!(path) do
    with {:ok, {_, [compile_info: info]}} <-
           :beam_lib.chunks(String.to_charlist(path), [:compile_info]),
         source when is_list(source) <- info[:source] do
      List.to_string(source)
    else
      _ -> raise ArgumentError, "Recompile #{Path.basename(path)} with source information."
    end
  end

  defp visible_module(path, filter) do
    module = String.to_atom(Path.basename(path, ".beam"))

    case Code.fetch_docs(path) do
      {:docs_v1, _, _, _, :hidden, _, _} -> []
      {:docs_v1, _, _, _, _, meta, _} -> if filter.(module, meta), do: [{module, meta}], else: []
      _ -> raise ArgumentError, "Recompile #{inspect(module)} with documentation."
    end
  end

  defp filter_modules(nil), do: fn _, _ -> true end
  defp filter_modules(fun) when is_function(fun, 2), do: fun
  defp filter_modules(%Regex{} = regex), do: fn module, _ -> Atom.to_string(module) =~ regex end

  defp filter_modules(pattern) when is_binary(pattern),
    do: filter_modules(Regex.compile!(pattern))

  defp filter_modules(_), do: raise(ArgumentError, "Invalid ExDoc :filter_modules in mix.exs.")

  defp guides(docs, mode) do
    extras =
      Enum.map(docs[:extras] || [], fn
        {file, _} -> to_string(file)
        file -> to_string(file)
      end)

    guides = Path.wildcard("guides/**/*.{md,livemd}") |> Enum.filter(&File.regular?/1)

    case mode do
      :files ->
        missing =
          for path <- extras,
              not String.starts_with?(path, ["https://", "http://"]),
              not File.regular?(path),
              do: "Restore #{path} or remove it from ExDoc extras."

        missing ++ for path <- guides -- extras, do: "List #{path} in ExDoc extras."

      :navigation ->
        membership(for(path <- guides, path in extras, do: {path, %{}}), docs, :groups_for_extras)
    end
  end

  defp membership(items, docs, key) do
    patterns = Enum.flat_map(docs[key] || [], fn {_, patterns} -> List.wrap(patterns) end)

    for {item, meta} <- items,
        not Enum.any?(patterns, fn
          %Regex{} = regex -> Regex.match?(regex, label(item))
          predicate when is_function(predicate, 1) -> predicate.(meta)
          pattern -> pattern == item or pattern == label(item)
        end),
        do: "Add #{label(item)} to #{key} in mix.exs."
  end

  defp label(item) when is_atom(item), do: inspect(item)
  defp label(item), do: item

  defp examples do
    misplaced =
      for file <- Path.wildcard("lib/**/examples/**/*.{exs,livemd}"),
          do: "Move #{file} under examples/."

    if Path.wildcard("examples/**/*.{exs,livemd}") != [] and
         not File.regular?("examples/README.md"),
       do: ["Add examples/README.md." | misplaced],
       else: misplaced
  end

  defp lessons do
    for dir <- Path.wildcard("examples/[0-9][0-9]_*/[0-9][0-9]_[0-9][0-9]_*"),
        File.dir?(dir),
        issue <- lesson(dir),
        do: issue
  end

  defp lesson(dir) do
    readme = Path.join(dir, "README.md")
    prefix = dir |> Path.dirname() |> Path.basename() |> String.slice(0, 2)

    tested =
      Enum.any?([dir, "test/" <> dir], fn root ->
        Enum.any?(Path.wildcard(root <> "/**/*_test.exs"), &File.regular?/1)
      end)

    for {false, issue} <- [
          {String.starts_with?(Path.basename(dir), prefix <> "_"),
           "Use the #{prefix}_ prefix for #{dir}."},
          {File.regular?(readme) and
             Regex.match?(~r/\bmix test(?:\.examples)?\b/, File.read!(readme)),
           "Document mix test in #{readme}."},
          {tested, "Add a test in #{dir} or test/#{dir}."}
        ],
        do: issue
  end
end
