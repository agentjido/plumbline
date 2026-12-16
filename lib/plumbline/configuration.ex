defmodule Plumbline.Configuration do
  @moduledoc "Apply explicit project selections and overrides to the catalog and discovered modules."

  alias Plumbline.Catalog

  @file_name ".plumbline.exs"
  @type selection :: {atom(), String.t(), keyword() | nil, boolean()}

  @doc "Read project configuration once. Reject repeated keys after alias resolution."
  @spec read([Catalog.candidate()], [atom()]) :: {[selection()], keyword()}
  def read(candidates, extra) do
    {plugins, overrides} = Keyword.pop(settings(), :plugins, [])
    additions = additions(plugins)
    known = Enum.map(candidates, &elem(&1, 0))
    added = for {name, _} <- additions, name not in known, do: {name, true, @file_name}
    names = known ++ Keyword.keys(additions) ++ extra
    Keyword.validate!(overrides, names)
    items = Enum.uniq_by(candidates ++ added, &elem(&1, 0))

    {Enum.map(items, &select(&1, additions, overrides)), Keyword.take(overrides, extra)}
  end

  @doc "Resolve an override while preserving automatic activation for settings alone."
  @spec setting(atom(), boolean(), String.t(), keyword()) :: {boolean(), keyword(), String.t()}
  def setting(name, active, source, overrides) do
    default = if active, do: source, else: "no #{source}"

    case Keyword.fetch(overrides, name) do
      :error ->
        {active, [], default}

      {:ok, enabled} when is_boolean(enabled) ->
        {enabled, [], @file_name}

      {:ok, opts} ->
        validate_options!(opts, name)
        {enabled, settings} = Keyword.pop(opts, :enabled, active)

        unless is_boolean(enabled),
          do: Mix.raise("Expected a boolean for #{inspect(name)} enabled.")

        reason = if active or Keyword.has_key?(opts, :enabled), do: @file_name, else: default
        {enabled, settings, reason}
    end
  end

  defp select({name, active, source}, additions, overrides) do
    inline = Keyword.get(additions, name)

    {enabled, opts, reason} =
      if inline,
        do: setting(name, true, @file_name, overrides),
        else: setting(name, active, source, overrides)

    override = Keyword.get(overrides, name)

    required =
      inline != nil or override == true or
        (is_list(override) and Keyword.get(override, :enabled) == true)

    {name, reason, if(enabled, do: Keyword.merge(inline || [], opts)), required}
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

  defp additions(plugins) when is_list(plugins) do
    plugins |> Enum.map(&addition/1) |> unique!()
  end

  defp additions(_), do: Mix.raise("Expected a list of modules in #{@file_name} plugins.")

  defp addition(module) when is_atom(module), do: addition({module, []})

  defp addition({module, opts}) when is_atom(module) do
    unless String.starts_with?(Atom.to_string(module), "Elixir.") do
      Mix.raise("Expected a plugin module in #{@file_name}, got #{inspect(module)}.")
    end

    validate_options!(opts, module)
    {Catalog.key(module), opts}
  end

  defp addition(value), do: Mix.raise("Invalid plugin entry in #{@file_name}: #{inspect(value)}.")

  defp unique!(values) do
    keys = Keyword.keys(values)

    case keys -- Enum.uniq(keys) do
      [] -> values
      [key | _] -> Mix.raise("Duplicate #{@file_name} entry for #{inspect(key)}.")
    end
  end

  defp validate_options!(opts, name) do
    unless Keyword.keyword?(opts),
      do: Mix.raise("Invalid #{@file_name} settings for #{inspect(name)}.")

    keys = Keyword.keys(opts)

    case keys -- Enum.uniq(keys) do
      [] ->
        :ok

      [key | _] ->
        Mix.raise("Duplicate #{@file_name} option #{inspect(key)} for #{inspect(name)}.")
    end
  end
end
