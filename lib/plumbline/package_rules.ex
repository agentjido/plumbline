defmodule Plumbline.PackageRules do
  @moduledoc "Objective package structure checks for the Documented standard."

  @doc "Check the compiled project and its effective ExDoc configuration."
  @spec current() :: [String.t()]
  def current do
    opts = Mix.Project.config()[:docs] || []
    docs = if is_function(opts, 0), do: opts.(), else: opts
    filter = Keyword.get(docs, :filter_modules, fn _, _ -> true end)

    modules =
      for path <- Path.wildcard(Path.join(Mix.Project.compile_path(), "Elixir.*.beam")),
          {:ok, {mod, _}} = :beam_lib.chunks(String.to_charlist(path), [:attributes]),
          item = visible(mod, filter),
          item,
          do: item

    assess(docs, modules)
  end

  defp visible(mod, filter) do
    case Code.fetch_docs(mod) do
      {:docs_v1, _, _, _, :hidden, _, _} -> nil
      {:docs_v1, _, _, _, _, metadata, _} -> if filter.(mod, metadata), do: {mod, metadata}
      _ -> Mix.raise("Cannot inspect documentation for #{inspect(mod)}")
    end
  end

  @doc "Return stable findings for visible modules and files in the working folder."
  @spec assess(keyword(), [{module(), map()}]) :: [String.t()]
  def assess(docs, modules) do
    extras =
      Enum.map(docs[:extras] || [], fn
        {file, _} -> to_string(file)
        file -> to_string(file)
      end)

    guides = Path.wildcard("guides/**/*.{md,livemd}") |> Enum.filter(&File.regular?/1)
    missing = for file <- extras, not File.regular?(file), do: "extra_missing #{file}"
    omitted = for file <- guides, file not in extras, do: "guide_unlisted #{file}"
    groups = membership(modules, docs[:groups_for_modules] || [], :groups_for_modules)
    pages = for path <- guides, path in extras, do: {path, %{}}
    navigation = membership(pages, docs[:groups_for_extras] || [], :groups_for_extras)
    Enum.sort(missing ++ omitted ++ groups ++ navigation ++ examples())
  end

  defp membership([], _, _), do: []
  defp membership(_, [], key), do: ["#{key} missing in mix.exs"]

  defp membership(items, groups, key) do
    for {item, metadata} <- items,
        not Enum.any?(groups, &matches_group?(&1, item, metadata)) do
      "#{key} #{inspect(item)} unmatched"
    end
  end

  defp matches_group?({_label, patterns}, item, metadata) do
    Enum.any?(List.wrap(patterns), &matches?(&1, item, metadata))
  end

  defp matches?(%Regex{} = regex, item, _), do: Regex.match?(regex, label(item))
  defp matches?(predicate, _, meta) when is_function(predicate, 1), do: predicate.(meta)
  defp matches?(pattern, item, _), do: pattern == item or pattern == label(item)
  defp label(item) when is_atom(item), do: inspect(item)
  defp label(item), do: item

  defp examples do
    scripts = Path.wildcard("examples/**/*.{exs,livemd}")

    index =
      if scripts != [] and not File.regular?("examples/README.md"),
        do: ["example_index missing examples/README.md"],
        else: []

    misplaced =
      for file <- Path.wildcard("lib/**/examples/**/*.{exs,livemd}"),
          do: "example_in_lib #{file}"

    index ++ misplaced ++ Enum.flat_map(lessons(), &lesson/1)
  end

  @doc "List the numbered lessons in the current package."
  @spec lessons() :: [String.t()]
  def lessons do
    Path.wildcard("examples/[0-9][0-9]_*/[0-9][0-9]_[0-9][0-9]_*") |> Enum.filter(&File.dir?/1)
  end

  defp lesson(dir) do
    mirrored = Path.join("test", dir)

    paths =
      for root <- [dir, mirrored],
          file <- Path.wildcard(Path.join(root, "**/*_test.exs")),
          File.regular?(file),
          do: file

    readme = Path.join(dir, "README.md")

    prefix = dir |> Path.dirname() |> Path.basename() |> String.slice(0, 2)

    checks = [
      {String.starts_with?(Path.basename(dir), prefix <> "_"),
       "lesson_prefix #{dir} expected #{prefix}"},
      {File.regular?(readme), "lesson_readme missing #{readme}"},
      {not File.regular?(readme) or
         Regex.match?(~r/\bmix test(?:\.examples)?\b/, File.read!(readme)),
       "lesson_command missing mix test in #{readme}"},
      {paths != [], "lesson_test missing #{dir} or #{mirrored}"}
    ]

    for {false, issue} <- checks, do: issue
  end
end
