defmodule Plumbline.Plan do
  @moduledoc "Resolve automatic checks and optional project overrides for the report and CI."

  alias Plumbline.Catalog
  alias Plumbline.Contract.{Context, Spec}
  alias Plumbline.Plugin
  alias Plumbline.PluginResolver
  alias Plumbline.Standards

  @file_name ".plumbline.exs"
  @type selection :: {atom(), String.t(), keyword() | nil, boolean()}
  @type entry :: {atom(), String.t(), Spec.t() | nil}
  @type t :: [entry()]
  @type execution :: Plumbline.Executor.check()

  @doc "Read the current Mix environment, project files and overrides."
  @spec current() :: t()
  def current do
    context = Context.current()
    {plugins, overrides} = Keyword.pop(settings(), :plugins, [])
    overrides = Catalog.overrides(overrides, context)
    unless is_list(plugins), do: Mix.raise("Expected a list of modules in #{@file_name} plugins.")
    inline = unique!(Enum.map(plugins, &addition/1))
    added = for {key, _} <- inline, do: {key, true, @file_name}
    candidates = Catalog.candidates(context) ++ discover(context.deps) ++ added
    ordered = Enum.uniq_by(candidates, &elem(&1, 0))
    steps = Keyword.keys(Standards.practices())
    Keyword.validate!(overrides, Enum.map(ordered, &elem(&1, 0)) ++ steps)

    checks =
      for {key, _, _} = item <- ordered, do: entry(select(item, overrides, inline[key]), context)

    practices = for key <- steps, do: select({key, false, "explicit opt-in"}, overrides, nil)
    checks ++ Catalog.practices(practices, context)
  rescue
    error in ArgumentError ->
      Mix.raise("Invalid Plumbline configuration. #{Exception.message(error)}")
  end

  defp entry({name, reason, nil, _}, _), do: {name, reason, nil}

  defp entry({name, reason, opts, required}, context) do
    case PluginResolver.resolve(name, opts, context) do
      {:disabled, why} when required -> Mix.raise("Required #{inspect(name)} is disabled: #{why}")
      {:disabled, why} -> {name, why, nil}
      check -> {name, reason, check}
    end
  rescue
    error in ArgumentError ->
      Mix.raise("Invalid settings for #{inspect(name)}: #{Exception.message(error)}")
  end

  # Read only the attributes of compiled direct dependencies. Do not run their
  # module loaders or start applications just to find behaviours.
  defp discover(deps) do
    for app <- deps,
        app != :plumbline,
        dir = :code.lib_dir(app),
        is_list(dir),
        file <- Path.wildcard(Path.join(to_string(dir), "ebin/Elixir.*.beam")),
        {:ok, {mod, [attributes: attrs]}} <- [
          :beam_lib.chunks(String.to_charlist(file), [:attributes])
        ],
        Plugin in List.flatten(Keyword.get_values(attrs, :behaviour)) do
      {mod, true, "dependency #{app}"}
    end
  end

  @doc "Bind each executable specification to its stable ID and provider."
  @spec executions(t()) :: [execution()]
  def executions(plan) do
    for {key, _, spec} <- plan, spec != nil do
      %{id: Standards.task(key), provider: Catalog.provider(key), spec: spec}
    end
  end

  @doc "Build a standalone preview of the baseline and selected plugins."
  @spec preview([atom()]) :: t()
  def preview(plugins) when is_list(plugins) do
    baseline = Catalog.baseline()
    extra = plugins |> Enum.map(&Catalog.key/1) |> Enum.uniq()
    context = Context.current()
    for key <- (extra -- baseline) ++ baseline, do: entry({key, "preview", [], true}, context)
  end

  def preview(_), do: Mix.raise("Expected a list of Plumbline plugins.")

  defp select({key, active, source}, overrides, inline) do
    opts = override!(Keyword.get(overrides, key, []), key)
    {enabled, settings} = Keyword.pop(opts, :enabled, active or inline != nil)

    cond do
      inline != nil or Keyword.has_key?(opts, :enabled) ->
        {key, @file_name, if(enabled, do: Keyword.merge(inline || [], settings)), true}

      not active ->
        {key, "no #{source}", nil, false}

      true ->
        reason = if Keyword.has_key?(overrides, key), do: @file_name, else: source
        {key, reason, settings, false}
    end
  end

  defp override!(value, _) when is_boolean(value), do: [enabled: value]

  defp override!(value, key) do
    opts = options!(value, key)

    unless is_boolean(Keyword.get(opts, :enabled, true)),
      do: Mix.raise("Expected a boolean for #{inspect(key)} enabled.")

    opts
  end

  defp settings do
    if File.regular?(@file_name) do
      {values, _} = Code.eval_file(@file_name)
      unless Keyword.keyword?(values), do: Mix.raise("Expected a keyword list in #{@file_name}.")
      unique!(Enum.map(values, fn {key, opts} -> {Catalog.key(key), opts} end))
    else
      []
    end
  end

  defp addition(module) when is_atom(module), do: addition({module, []})

  defp addition({module, opts}) when is_atom(module) do
    unless String.starts_with?(Atom.to_string(module), "Elixir.") do
      Mix.raise("Expected a plugin module in #{@file_name}, got #{inspect(module)}.")
    end

    {Catalog.key(module), options!(opts, module)}
  end

  defp addition(value), do: Mix.raise("Invalid plugin entry in #{@file_name}: #{inspect(value)}.")

  defp options!(opts, name) do
    unless Keyword.keyword?(opts),
      do: Mix.raise("Invalid #{@file_name} settings for #{inspect(name)}.")

    unique!(opts, name)
  end

  defp unique!(values, owner \\ nil) do
    keys = Keyword.keys(values)

    case keys -- Enum.uniq(keys) do
      [] ->
        values

      [key | _] when is_nil(owner) ->
        Mix.raise("Duplicate #{@file_name} entry for #{inspect(key)}.")

      [key | _] ->
        Mix.raise("Duplicate #{@file_name} option #{inspect(key)} for #{inspect(owner)}.")
    end
  end
end
