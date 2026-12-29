defmodule Plumbline.Config do
  @moduledoc "Resolve trusted project declarations into an ordered Core standard."

  alias Plumbline.{Check, Standard}
  alias Plumbline.Plugins.GitHub.Repository
  alias Plumbline.Plugins.{PackageRules, PublicAPI}

  alias Plumbline.Plugins.Mix.{
    Compile,
    Credo,
    Dependencies,
    Dialyzer,
    Doctor,
    ExDNA,
    Format,
    PlumblineCredo,
    Reach,
    Test,
    UnusedDeps,
    Xref
  }

  alias Plumbline.Standards.{Jido, JidoLLM}

  @plugins %{
    http: Plumbline.Plugins.HTTP,
    performance: Plumbline.Performance,
    examples: Plumbline.Plugins.Examples,
    behavior: Plumbline.Plugins.Behavior,
    test_evidence: Plumbline.Plugins.TestEvidence,
    test_suite: Plumbline.Plugins.TestSuite,
    compile: Compile,
    credo: Credo,
    dependencies: Dependencies,
    plumbline_credo: PlumblineCredo,
    doctor: Doctor,
    dialyzer: Dialyzer,
    ex_dna: ExDNA,
    reach: Reach,
    package_rules: PackageRules,
    inventory: Plumbline.Plugins.Inventory,
    public_api: PublicAPI,
    mutation: Plumbline.Plugins.Mutation,
    llm: Plumbline.Plugins.LLM,
    format: Format,
    test: Test,
    unused_deps: UnusedDeps,
    xref: Xref,
    github: Repository
  }

  @doc false
  @spec local?(map(), [String.t()]) :: boolean()
  def local?(check, trusted \\ [])

  def local?(%{metadata: %{provider: {plugin, _}}}, trusted),
    do:
      plugin not in [
        Plumbline.Plugins.TestEvidence,
        Repository,
        Plumbline.Performance,
        Plumbline.Plugins.HTTP
      ] and
        (plugin in Map.values(@plugins) or inspect(plugin) in trusted)

  def local?(_, _), do: false

  @doc """
  Load the project standard from a trusted Elixir file.

  Use the application default only when the file is absent. If you supply
  a GitHub repository, append its basic checks to the selected standard.
  """
  @spec load!(Path.t(), String.t() | nil) :: Plumbline.Standard.t()
  def load!(path \\ ".plumbline.exs", github \\ nil) do
    declarations =
      case File.read(path) do
        {:ok, source} ->
          eval(source, path)

        {:error, :enoent} ->
          List.wrap(Application.get_env(:plumbline, :default, :plumbline_default))

        {:error, reason} ->
          raise File.Error, reason: reason, action: "read", path: path
      end

    unless is_list(declarations) and declarations != [],
      do: raise(ArgumentError, "expected a nonempty list of checks or standards")

    extra = if github, do: [github: [repo: github]], else: []
    standard!("project", declarations ++ extra)
  rescue
    e in ArgumentError ->
      reraise ArgumentError, "#{path}: #{Exception.message(e)}", __STACKTRACE__
  end

  # A project plugin can live in the file. Plumbline and the project's own
  # tests may load the file more than once in one VM, so redefine it quietly.
  defp eval(source, path) do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)

    try do
      elem(Code.eval_string(source, [], file: path), 0)
    after
      Code.put_compiler_option(:ignore_module_conflict, previous)
    end
  end

  @doc "Expand checks, named branches and reusable standards in declaration order."
  @spec standard!(String.t(), list()) :: Plumbline.Standard.t()
  def standard!(id, declarations), do: build(id, declarations, [])

  # Insert an omitted built-in prerequisite locally. An explicit declaration
  # stays in place so Standard can report an ordering error.
  defp build(id, declarations, stack) do
    members =
      declarations
      |> expand(stack)
      |> prerequisite("test", Test, [Test])
      |> prerequisite("compile", Compile, [PublicAPI, PackageRules])

    Standard.new!(id, members)
  end

  defp prerequisite(members, id, plugin, dependents) do
    declared? = Enum.any?(members, &match?(%Check{id: ^id, fact: ^id}, &1))

    index =
      Enum.find_index(members, fn
        %Check{metadata: %{provider: {provider, _}}, requires: ids} ->
          provider in dependents and id in ids

        _ ->
          false
      end)

    if index && not declared?, do: List.insert_at(members, index, hd(bind(plugin))), else: members
  end

  @doc false
  @spec focus!(Standard.t(), String.t()) :: Standard.t()
  def focus!(standard, selector), do: subset(standard, select!(standard, selector))

  # The selected checks, the checks that build on them, and their prerequisites.
  @doc false
  @spec from!(Standard.t(), String.t()) :: Standard.t()
  def from!(standard, selector),
    do: subset(standard, dependents(standard.checks, select!(standard, selector)))

  # Every check that no `from!/2` with these selectors would select. The
  # excluded checks include all their dependents, so no remaining check needs one.
  @doc false
  @spec except!(Standard.t(), [String.t()]) :: Standard.t()
  def except!(standard, selectors) do
    excluded =
      selectors
      |> Enum.flat_map(&dependents(standard.checks, select!(standard, &1)))
      |> MapSet.new(& &1.id)

    case Enum.reject(standard.checks, &MapSet.member?(excluded, &1.id)) do
      [] -> Mix.raise("--except leaves no checks to run")
      rest -> subset(standard, rest)
    end
  end

  # Prerequisites come first, so one pass in declaration order finds every dependent.
  defp dependents(checks, selected) do
    ids = MapSet.new(selected, & &1.id)

    checks
    |> Enum.reduce(ids, fn check, ids ->
      if Enum.any?(check.requires, &MapSet.member?(ids, &1)),
        do: MapSet.put(ids, check.id),
        else: ids
    end)
    |> then(fn ids -> Enum.filter(checks, &MapSet.member?(ids, &1.id)) end)
  end

  defp subset(standard, selected) do
    checks = standard.checks
    by_id = Map.new(checks, &{&1.id, &1})
    ids = include_required(Enum.map(selected, & &1.id), by_id, %{})
    focused = for check <- checks, Map.has_key?(ids, check.id), do: focus_check(check, checks)
    %{standard | checks: focused}
  end

  defp select!(standard, selector) do
    checks = standard.checks
    by_id = Map.new(checks, &{&1.id, &1})
    exact = by_id[selector] || by_id[standard.id <> "." <> selector]
    suffix = Enum.filter(checks, &String.ends_with?(&1.id, "." <> selector))
    group = plugin_checks(checks, selector)

    selected =
      cond do
        exact ->
          [exact]

        # A configured group such as examples takes priority over package_rules.examples.
        Enum.any?(group, &String.starts_with?(&1.fact, selector <> ".")) ->
          group

        length(suffix) == 1 ->
          suffix

        suffix != [] ->
          Mix.raise(
            "Ambiguous selector #{selector}. Choose one of #{Enum.map_join(suffix, ", ", & &1.id)}"
          )

        true ->
          group
      end

    if selected == [],
      do: Mix.raise("Unknown selector #{inspect(selector)}. Select a configured check or plugin.")

    selected
  end

  defp focus_check(%{fact: "coverage", metadata: %{provider: {Test, _}}} = check, checks),
    do: put_in(check.metadata[:test_args], Test.selection_args(checks))

  defp focus_check(check, _), do: check

  defp plugin_checks(checks, selector) do
    plugin =
      Enum.find_value(@plugins, fn {name, mod} -> if to_string(name) == selector, do: mod end)

    Enum.filter(checks, fn check ->
      (selector == "test_evidence" and check.fact == "test_isolation") or
        match?(%{provider: {^plugin, _}}, check.metadata) or
        (plugin != nil and String.starts_with?(check.fact, selector <> "."))
    end)
  end

  defp include_required([], _, seen), do: seen

  defp include_required([id | rest], checks, seen) do
    if Map.has_key?(seen, id),
      do: include_required(rest, checks, seen),
      else: include_required(checks[id].requires ++ rest, checks, Map.put(seen, id, true))
  end

  defp expand([_ | _] = entries, stack) when is_list(entries) do
    entries
    |> Enum.flat_map(fn
      %Check{} = check -> [check]
      %Standard{} = standard -> [standard]
      name when is_atom(name) -> resolve(name, [], stack)
      {name, opts} when is_atom(name) and is_list(opts) -> resolve(name, opts, stack)
      bad -> raise ArgumentError, "invalid Plumbline declaration #{inspect(bad)}"
    end)
    |> prefer_explicit()
  end

  defp expand(bad, _),
    do: raise(ArgumentError, "expected a nonempty declaration list, got #{inspect(bad)}")

  # A package can already select a discovered lesson or scenario.
  # Keep its explicit provider and scope. Ordinary duplicates still fail validation.
  defp prefer_explicit(members) do
    chosen =
      for %Check{metadata: %{provider: {mod, _}} = meta} = check <- members,
          !meta[:fallback_for],
          into: MapSet.new(),
          do: {mod, check.fact, meta[:selection]}

    Enum.reject(members, fn
      %Check{metadata: %{provider: {mod, _}, fallback_for: fact} = meta} ->
        MapSet.member?(chosen, {mod, fact, meta[:selection]})

      _ ->
        false
    end)
  end

  defp resolve(:plumbline_default, [], stack), do: expand([:compile, :format, :test], stack)

  defp resolve(:plumbline_default, _, _),
    do: raise(ArgumentError, ":plumbline_default is reserved and takes no options")

  defp resolve(:jido, opts, stack), do: resolve(Jido, opts, stack)
  defp resolve(:jido_llm, opts, stack), do: resolve(JidoLLM, opts, stack)

  defp resolve(name, entries, stack) do
    module = Map.get(@plugins, name, name)

    cond do
      Code.ensure_loaded?(module) and function_exported?(module, :checks, 1) ->
        if module in stack, do: raise(ArgumentError, "recursive standard #{inspect(module)}")
        expand(module.checks(options!(name, entries)), [module | stack])

      function_exported?(module, :check, 0) ->
        opts = options!(name, entries)

        options =
          if function_exported?(module, :options!, 1),
            do: module.options!(opts),
            else: Keyword.validate!(opts, [])

        bind(module, options)

      entries != [] and not String.starts_with?(Atom.to_string(name), "Elixir.") ->
        [build(Atom.to_string(name), entries, stack)]

      true ->
        raise ArgumentError, "unknown check or standard #{inspect(name)}"
    end
  end

  defp options!(name, opts) do
    unless Keyword.keyword?(opts) and length(opts) == map_size(Map.new(opts)),
      do: raise(ArgumentError, "#{inspect(name)} is reserved and expects unique keyword options")

    opts
  end

  @doc "Attach the selected plugin and its options to each check for later collection."
  @spec bind(module(), keyword()) :: [Plumbline.Check.t()]
  def bind(plugin, options \\ []) do
    for check <- List.wrap(plugin.check()) do
      %{check | metadata: Map.put(check.metadata, :provider, {plugin, options})}
    end
  end
end
