defmodule Plumbline.Plan do
  @moduledoc "Resolve automatic checks and optional project overrides for the report and CI."

  alias Plumbline.API
  alias Plumbline.Plugin
  alias Plumbline.Standards

  @type entry :: {atom(), String.t(), Plugin.check() | nil}
  @type t :: [entry()]

  @doc "Read the current Mix environment, project files and overrides."
  @spec current() :: t()
  def current do
    deps = Mix.Project.deps_paths(depth: 1) |> Map.keys() |> Enum.sort()
    lockfile = Mix.Project.config()[:lockfile] || "mix.lock"

    defaults = Enum.map(Standards.keys(), &default(&1, lockfile))
    packs = for app <- Plugin.credo_packages(), do: {app, app in deps, "direct dependency"}
    tools = for app <- [:ex_dna, :covenant, :reach], do: {app, app in deps, "direct dependency"}
    candidates = defaults ++ packs ++ tools ++ discover(deps)
    overrides = overrides(candidates)

    entries = Enum.map(candidates, &resolve(&1, overrides)) ++ practices(overrides)

    if match?({:credo, _, nil}, List.keyfind(entries, :credo, 0)) do
      Enum.map(entries, &disable_pack/1)
    else
      entries
    end
  rescue
    error in ArgumentError ->
      Mix.raise("Invalid Plumbline configuration. #{Exception.message(error)}")
  end

  defp default(:format, _), do: {:format, File.regular?(".formatter.exs"), ".formatter.exs"}
  defp default(:compile, _), do: {:compile, true, "built-in"}
  defp default(:unused_deps, lockfile), do: {:unused_deps, File.regular?(lockfile), lockfile}
  defp default(:package_rules, _), do: {:package_rules, false, "explicit opt-in"}
  defp default(:inventory, _), do: {:inventory, false, "explicit opt-in"}
  defp default(name, _), do: {name, true, "baseline"}

  defp practices(overrides) do
    Enum.flat_map(Standards.practices(), fn {key, _} ->
      case setting(key, false, "explicit opt-in", overrides) do
        {true, opts, reason} ->
          [{key, reason, Plugin.resolve(Plumbline.Plugins.Practice, [step: key] ++ opts)}]

        {false, _, _} when key == :api ->
          api_check()

        _ ->
          []
      end
    end)
  end

  # A contract is active by its presence. Project overrides cannot turn it off.
  defp api_check do
    case API.files() do
      [] ->
        []

      files ->
        paths = Enum.map(files, &elem(&1, 0))
        [{:api, "test/plumbline", {["plumbline.api.check" | paths], "public API contracts"}}]
    end
  end

  defp disable_pack({name, _, {:credo, _, _}}), do: {name, "credo disabled", nil}
  defp disable_pack(entry), do: entry

  defp resolve({name, active, source}, overrides) do
    {enabled, opts, reason} = setting(name, active, source, overrides)
    {name, reason, if(enabled, do: Plugin.resolve(name, opts))}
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
        Plugin in Keyword.get(attrs, :behaviour, []) do
      {mod, true, "dependency #{app}"}
    end
  end

  defp overrides(candidates) do
    if File.regular?(".plumbline.exs") do
      {settings, _} = Code.eval_file(".plumbline.exs")
      names = Enum.map(candidates, &elem(&1, 0)) ++ Keyword.keys(Standards.practices())

      unless Keyword.keyword?(settings) do
        Mix.raise("Expected a keyword list in .plumbline.exs.")
      end

      Keyword.validate!(settings, names)
    else
      []
    end
  end

  defp setting(name, active, source, overrides) do
    case Keyword.fetch(overrides, name) do
      :error ->
        {active, [], if(active, do: source, else: "no #{source}")}

      {:ok, enabled} when is_boolean(enabled) ->
        {enabled, [], ".plumbline.exs"}

      {:ok, opts} ->
        unless Keyword.keyword?(opts),
          do: Mix.raise("Invalid .plumbline.exs settings for #{inspect(name)}.")

        {enabled, settings} = Keyword.pop(opts, :enabled, active)

        unless is_boolean(enabled),
          do: Mix.raise("Expected a boolean for #{inspect(name)} enabled.")

        reason =
          if not active and not Keyword.has_key?(opts, :enabled),
            do: "no #{source}",
            else: ".plumbline.exs"

        {enabled, settings, reason}
    end
  end
end
