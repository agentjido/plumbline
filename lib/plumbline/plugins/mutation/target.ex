defmodule Plumbline.Plugins.Mutation.Target do
  @moduledoc false
  alias Plumbline.Evidence
  alias Plumbline.Plugins.Mutation.{Mutant, Mutator, Operators}

  @dir "test/plumbline/mutations"
  @overrides ~w(contracts modules exunit controls macros recompile selective_recompile)a
  @type t :: map()
  @typep edit :: Mutant.t() | nil

  @doc false
  @spec valid_name?(term()) :: boolean()
  def valid_name?(name), do: is_binary(name) and Regex.match?(~r/\A[\w-]+(?:\.[\w-]+)*\z/, name)

  @doc "Parse a literal target, expand its paths, then number sites before any focused run."
  @spec load!(String.t(), keyword()) :: t()
  def load!(name, opts \\ []) do
    unless valid_name?(name),
      do: raise(ArgumentError, "invalid mutation target #{inspect(name)}")

    dir = Keyword.get(opts, :contracts, @dir)
    file = Path.join(dir, name <> ".exs")
    {definitions, target} = options!(file, opts)
    {sources, asts, edits} = sources!(target)
    callers = paths!(target[:recompile] || [], "**/*.ex")

    if Enum.any?(callers, &(&1 in sources)),
      do: raise(ArgumentError, "cannot recompile a target as a caller")

    suites = for key <- [:exunit, :lynx], target[key], do: {to_string(key), paths!(target[key])}

    controls = paths!(target[:controls] || [])
    tests = Enum.flat_map(suites, &elem(&1, 1))

    if Enum.any?(controls, &(&1 in tests)),
      do: raise(ArgumentError, "control files must be separate from the selected suites")

    files =
      definitions ++
        ["test/test_helper.exs"] ++ sources ++ callers ++ tests ++ controls

    %{
      name: name,
      overrides: Map.new(Keyword.take(opts, @overrides)),
      auto: target[:sites] == :auto,
      macros: target[:macros] || false,
      source: hd(sources),
      ast: asts[hd(sources)],
      module: Module.concat([hd(edits).module]),
      modules: edits |> Enum.map(&Module.concat([&1.module])) |> Enum.uniq(),
      sources: sources,
      asts: asts,
      callers: callers,
      selective: target[:selective_recompile] || false,
      suites: suites,
      controls: controls,
      variants: [{"baseline", nil} | variants(edits, target[:sites], length(sources) > 1)],
      fingerprint: fingerprint(files, target),
      reviews: Path.join(dir, name <> ".reviews.json"),
      report: Evidence.mutation(name)
    }
  end

  @doc "Keep diagnostic controls separate from suites that receive detection credit."
  @spec suites(t()) :: [{String.t(), [Path.t()]}]
  def suites(%{controls: []} = plan), do: plan.suites
  def suites(plan), do: List.insert_at(plan.suites, -1, {"control", plan.controls})

  @doc "Compare the original and changes that survived at least one suite."
  @spec compare?(t(), map()) :: boolean()
  def compare?(plan, row) do
    plan.controls != [] and
      (row["site"] == "baseline" or
         Enum.any?(plan.suites, fn {key, _} -> row[key]["status"] == "survived" end))
  end

  @doc "Rebuild the selected change from the private copy before running any tests."
  @spec worker!(String.t(), non_neg_integer(), map()) :: t()
  def worker!(name, index, input) do
    opts =
      for key <- @overrides,
          field = Atom.to_string(key),
          Map.has_key?(input["overrides"], field),
          do: {key, input["overrides"][field]}

    plan = load!(name, opts)
    {_, edit} = Enum.fetch!(plan.variants, index)

    unless (edit && Mutant.to_map(edit)) == input["mutation"],
      do: raise(ArgumentError, "Mutation selection changed. Rerun #{name}.")

    Map.merge(plan, %{
      seed: input["seed"],
      timeout: input["timeout"],
      fail_fast: input["fail_fast"],
      dependencies: input["dependencies"],
      preferred: input["preferred"],
      control: input["control"]
    })
  end

  defp options!(file, overrides) do
    {definitions, opts} =
      case File.read(file) do
        {:ok, source} -> {[file], Code.string_to_quoted!(source, file: file)}
        {:error, :enoent} -> {[], [sites: :auto]}
        {:error, reason} -> raise File.Error, reason: reason, action: "read", path: file
      end

    unless Keyword.keyword?(opts) and length(opts) == map_size(Map.new(opts)),
      do: raise(ArgumentError, "expected a literal keyword list with unique keys in #{file}")

    opts =
      opts
      |> Keyword.validate!([
        :source,
        :exunit,
        :lynx,
        :controls,
        :sites,
        :modules,
        :operators,
        :macros,
        :recompile,
        :selective_recompile
      ])
      |> Keyword.put_new(:sites, :auto)
      |> Keyword.merge(
        Keyword.take(overrides, [
          :exunit,
          :controls,
          :modules,
          :macros,
          :recompile,
          :selective_recompile
        ])
      )

    validate_paths!(opts, file)
    validate_selection!(opts, file)
    {definitions, opts}
  end

  defp validate_paths!(opts, file) do
    unless paths?(Keyword.get(opts, :source, opts[:modules])) and paths?(opts[:exunit]) and
             (is_nil(opts[:controls]) or paths?(opts[:controls])) and
             (is_nil(opts[:lynx]) or paths?(opts[:lynx])) and
             (opts[:sites] == :auto or match?([_ | _], opts[:sites])) do
      raise ArgumentError, "expected source, exunit, optional lynx and nonempty sites in #{file}"
    end
  end

  defp validate_selection!(opts, file) do
    unless is_boolean(Keyword.get(opts, :macros, false)) and
             is_boolean(Keyword.get(opts, :selective_recompile, false)) and
             Enum.all?(Keyword.take(opts, [:modules, :recompile]), &paths?(elem(&1, 1))) and
             valid_operators?(opts[:operators]) do
      raise ArgumentError, "invalid mutation selection in #{file}"
    end

    if (opts[:recompile] || opts[:selective_recompile]) && !opts[:macros],
      do: raise(ArgumentError, "recompile requires macros")
  end

  defp valid_operators?(nil), do: true
  defp valid_operators?([_ | _] = ops), do: Enum.all?(ops, &(&1 in Mutant.operators()))
  defp valid_operators?(_), do: false

  defp paths?(path) when is_binary(path), do: String.trim(path) != ""
  defp paths?([_ | _] = paths), do: Enum.all?(paths, &(is_binary(&1) and paths?(&1)))
  defp paths?(_), do: false

  defp paths!(patterns, glob \\ "**/*_test.exs") do
    patterns |> List.wrap() |> Enum.flat_map(&expand!(&1, glob)) |> Enum.uniq()
  end

  defp expand!(pattern, glob) do
    pattern = if File.dir?(pattern), do: Path.join(pattern, glob), else: pattern
    paths = Path.wildcard(pattern)
    if paths == [], do: raise(ArgumentError, "no mutation files match #{pattern}")

    Enum.map(paths, &local_file!/1)
  end

  defp local_file!(path) do
    relative = path |> Path.expand() |> Path.relative_to_cwd()
    resolved = :filelib.safe_relative_path(String.to_charlist(relative), ~c".")

    unless resolved != :unsafe and File.regular?(relative) and
             Path.extname(relative) in [".ex", ".exs"],
           do: raise(ArgumentError, "expected project source or test file, got #{path}")

    List.to_string(resolved)
  end

  defp sources!(target) do
    paths = if target[:source], do: paths!(target[:source], "**/*.ex"), else: project_sources()
    asts = Map.new(paths, &{&1, parse!(&1)})
    edits = candidates!(paths, asts, target)
    sources = if target[:source], do: paths, else: Enum.uniq(Enum.map(edits, & &1.file))
    {sources, Map.take(asts, sources), edits}
  end

  defp project_sources do
    for root <- Mix.Project.config()[:elixirc_paths] || ["lib"],
        file <- Path.wildcard(Path.join(root, "**/*.ex")),
        uniq: true,
        do: local_file!(file)
  end

  defp parse!(file) do
    case Mutator.parse(File.read!(file), file) do
      {:ok, ast} -> ast
      {:error, message} -> raise ArgumentError, message
    end
  end

  defp candidates!(sources, asts, opts) do
    scopes = List.wrap(opts[:modules])
    operators = opts[:operators] || Mutant.operators()

    all =
      for file <- sources,
          edit <- Mutator.sites(asts[file], file: file, macros: opts[:macros] || false),
          edit.operator in operators,
          do: edit

    for scope <- scopes,
        not Enum.any?(all, &matches?(&1, scope)),
        do: raise(ArgumentError, "no mutation candidates for #{scope}")

    scoped = select_modules(all, scopes)
    edits = if opts[:sites] == :auto, do: scoped, else: explicit!(opts[:sites], asts, scoped)

    if edits == [],
      do: raise(ArgumentError, "no mutation candidates in #{Enum.join(sources, ", ")}")

    if length(Enum.uniq(edits)) != length(edits), do: raise(ArgumentError, "duplicate site")
    Mutator.numbered(edits)
  end

  defp select_modules(edits, []), do: edits

  defp select_modules(edits, scopes) do
    for edit <- edits,
        owner =
          Enum.find(Mutant.modules(edit), fn mod ->
            Enum.any?(scopes, &matches_module?(mod, edit.function, &1))
          end),
        do: %{edit | module: owner}
  end

  defp matches?(edit, scope),
    do: Enum.any?(Mutant.modules(edit), &matches_module?(&1, edit.function, scope))

  defp matches_module?(mod, function, scope) do
    scope in [mod, "#{mod}.*", "#{mod}.#{function}"] or
      (String.ends_with?(scope, ".*") and
         String.starts_with?(mod, String.trim_trailing(scope, "*")))
  end

  # Keep the original expression shorthand and its first boundary swap.
  defp explicit!(sites, asts, edits) do
    nodes =
      Map.new(asts, fn {file, ast} ->
        {file, Macro.prewalker(ast) |> Enum.to_list() |> List.to_tuple()}
      end)

    swaps =
      edits
      |> Enum.filter(&(&1.operator in [:arithmetic_swap, :comparison_swap, :logical_swap]))
      |> Enum.uniq_by(&{&1.file, &1.index})
      |> Enum.map(fn edit ->
        node = elem(nodes[edit.file], edit.index - 1)

        replacement =
          case edit.replacement do
            {:/, meta, args} when edit.from == "*" -> {:+, meta, args}
            other -> other
          end

        %{edit | from: describe(node), to: describe(replacement), replacement: replacement}
      end)

    Enum.map(sites, fn site ->
      {expr, occurrence} =
        if is_tuple(site) and tuple_size(site) == 2, do: site, else: {site, nil}

      matches = Enum.filter(swaps, &(&1.from == expr))

      select(matches, occurrence) ||
        raise(ArgumentError, "missing or ambiguous mutation site #{inspect(site)}")
    end)
  end

  defp describe(node), do: node |> Operators.unwrap() |> Macro.to_string()
  defp select([node], nil), do: node
  defp select(matches, n) when is_integer(n) and n > 0, do: Enum.at(matches, n - 1)
  defp select(_, _), do: nil

  defp variants(edits, sites, multiple?) do
    for edit <- edits do
      at =
        cond do
          sites == :auto -> "#{Mutant.at(edit)} #{edit.operator}"
          multiple? -> Mutant.at(edit)
          true -> "#{edit.line}:#{edit.column}"
        end

      {"#{at} #{edit.from} -> #{edit.to}", edit}
    end
  end

  defp fingerprint(files, target) do
    inputs =
      Evidence.source_files() ++
        Enum.filter(Path.wildcard("test/fixtures/**/*"), &File.regular?/1) ++
        Enum.filter(~w(mix.exs mix.lock lean-toolchain), &File.regular?/1)

    hashes =
      (files ++ inputs) |> Enum.uniq() |> Enum.sort() |> Enum.map(&{&1, digest(File.read!(&1))})

    engine =
      for module <- [
            __MODULE__,
            Mutator,
            Operators,
            Plumbline.Plugins.Mutation.Compiler,
            Plumbline.Plugins.Mutation.Worker,
            Plumbline.Plugins.Mutation.Job
          ],
          do: module.module_info(:md5)

    digest({4, System.version(), System.otp_release(), engine, target, hashes})
  end

  @doc "Fingerprint a mutation input or result for comparison."
  @spec digest(term()) :: String.t()
  def digest(value), do: value |> :erlang.term_to_binary() |> :erlang.md5() |> Base.encode16()

  @doc "Apply one selected change or keep the original tree for the baseline."
  @spec apply(Macro.t(), edit()) :: Macro.t()
  def apply(ast, nil), do: ast
  def apply(ast, edit), do: Mutator.apply(ast, edit)
end
