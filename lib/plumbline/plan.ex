defmodule Plumbline.Plan do
  @moduledoc "Resolve automatic checks and optional project overrides for the report and CI."

  alias Plumbline.Catalog
  alias Plumbline.Configuration
  alias Plumbline.Plugin
  alias Plumbline.Plugin.{Context, Resolver, Spec}
  alias Plumbline.Standards

  @type entry :: {atom(), String.t(), Plugin.check() | Spec.t() | nil}
  @type t :: [entry()]
  @type execution :: Plumbline.Executor.check()

  @doc "Resolve one provider with the facts from this planning pass."
  @spec resolve(atom(), keyword(), Context.t()) ::
          Plugin.check() | Spec.t() | {:disabled, String.t()}
  defdelegate resolve(name, opts, context), to: Resolver

  @doc "Read the current Mix environment, project files and overrides."
  @spec current() :: t()
  def current do
    context = Context.current()
    candidates = Catalog.candidates(context) ++ discover(context.deps)
    {items, overrides} = Configuration.read(candidates, Keyword.keys(Standards.practices()))
    entries = Enum.map(items, &entry(&1, context)) ++ Catalog.practices(overrides, context)

    Catalog.prepare(entries)
  rescue
    error in ArgumentError ->
      Mix.raise("Invalid Plumbline configuration. #{Exception.message(error)}")
  end

  defp entry({name, reason, nil, _}, _), do: {name, reason, nil}

  defp entry({name, reason, opts, required}, context) do
    case resolve(name, opts, context) do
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

  @doc "Project command specifications to the public command tuples."
  @spec public(t()) :: [entry()]
  def public(plan) do
    Enum.map(plan, fn
      {key, reason, %Spec{args: args, description: text}} -> {key, reason, {args, text}}
      entry -> entry
    end)
  end

  @doc "Resolve the stable execution ID for this entry."
  @spec id(entry()) :: String.t()
  defdelegate id(entry), to: Catalog

  @doc "Preserve check IDs when preparing the commands for execution."
  @spec executions(t()) :: [execution()]
  def executions(plan) do
    for {key, _, check} = entry <- Catalog.commands(plan), check != nil do
      {provider, spec} = Catalog.adapt(key, check)
      %{id: id(entry), provider: provider, spec: spec}
    end
  end

  @doc "Preserve the command name helper for existing callers."
  @spec name(nonempty_list(String.t())) :: String.t()
  defdelegate name(args), to: Catalog

  @doc "Return the rule selection projected by the catalog."
  @spec rules_for(t()) :: [{module(), keyword()}]
  defdelegate rules_for(plan), to: Catalog

  @doc "Build a standalone preview of the baseline and selected plugins."
  @spec preview([atom()]) :: t()
  def preview(plugins) when is_list(plugins) do
    baseline = Catalog.baseline()
    extra = plugins |> Enum.map(&Catalog.key/1) |> Enum.uniq()
    context = Context.current()
    for key <- (extra -- baseline) ++ baseline, do: entry({key, "preview", [], true}, context)
  end

  def preview(_), do: Mix.raise("Expected a list of Plumbline plugins.")
end
