defmodule Plumbline.Plugin do
  @moduledoc """
  Describe a Mix command or contribute checks to the optional Credo run.
  Both the report and CI call `check/0`. Keep it free of side effects.
  Mix dependencies that implement this behaviour are discovered automatically.
  """

  alias Plumbline.Plugins

  @plugins %{
    ex_dna: Plugins.ExDNA,
    covenant: Plugins.Covenant,
    reach: Plugins.Reach,
    xref: Plugins.Xref,
    credo: Plugins.Credo,
    maintainability: Plugins.Maintainability,
    doctor: Plugins.Doctor,
    package_rules: Plugins.PackageRules,
    inventory: Plugins.Inventory,
    dialyzer: Plugins.Dialyzer,
    format: Plugins.Format,
    compile: Plugins.Compile,
    coverage: Plugins.Coverage,
    unused_deps: Plugins.UnusedDeps
  }
  @credo_plugins %{
    oeditus_credo: Plugins.OeditusCredo,
    ex_slop: Plugins.ExSlop,
    jump_credo_checks: Plugins.JumpCredoChecks,
    lex_credo: Plugins.LexCredo,
    credo_contrib: Plugins.CredoContrib,
    credo_naming: Plugins.CredoNaming
  }

  @type command :: {nonempty_list(String.t()), String.t()}
  @type check :: command() | {:credo, atom(), nonempty_list(module())}

  @doc "Return Mix arguments and a description or the source package and its Credo checks."
  @callback check() :: check()

  @doc "Apply settings from .plumbline.exs. Validate the options before using them."
  @callback check(keyword()) :: check()
  @optional_callbacks check: 1

  @doc "List the optional packages with a curated selection of Credo rules."
  @spec credo_packages() :: [atom()]
  def credo_packages, do: Map.keys(@credo_plugins)

  @doc "Resolve a built-in name or return the supplied plugin module."
  @spec module(term()) :: module()
  def module(plugin) when is_atom(plugin),
    do: Map.get(@plugins, plugin, Map.get(@credo_plugins, plugin, plugin))

  def module(plugin), do: Mix.raise("Invalid Plumbline plugin #{inspect(plugin)}.")

  @doc "Load and validate the check before running any commands."
  @spec resolve(atom(), keyword()) :: check()
  def resolve(name, settings \\ []) do
    plugin = module(name)

    unless Code.ensure_loaded?(plugin) and function_exported?(plugin, :check, 0) do
      Mix.raise("Unknown Plumbline plugin #{inspect(name)}. Expected a module with check/0.")
    end

    check = configure(plugin, settings)

    unless valid?(check) do
      Mix.raise("Invalid check from #{inspect(plugin)}. See Plumbline.Plugin.check/0.")
    end

    check
  end

  defp configure(plugin, []), do: plugin.check()

  defp configure(plugin, settings) do
    if function_exported?(plugin, :check, 1) do
      plugin.check(settings)
    else
      case plugin.check() do
        {:credo, _, _} = pack -> filter_rules(pack, settings)
        _ -> Mix.raise("Unsupported .plumbline.exs settings for #{inspect(plugin)}.")
      end
    end
  end

  defp filter_rules({:credo, app, rules}, settings) do
    excluded = Keyword.validate!(settings, exclude: [])[:exclude]

    unless is_list(excluded) and excluded -- rules == [] do
      Mix.raise("Unknown Credo rule in .plumbline.exs for #{inspect(app)}.")
    end

    if rules -- excluded == [] do
      Mix.raise("All rules excluded. Set #{app}: false in .plumbline.exs to disable the plugin.")
    end

    {:credo, app, rules -- excluded}
  end

  defp valid?({:credo, app, [_ | _] = rules}) when is_atom(app),
    do: Enum.all?(rules, &is_atom/1)

  defp valid?({[task | _] = args, policy}) when is_binary(policy),
    do: task not in ["", "plumbline", "plumbline.ci"] and Enum.all?(args, &is_binary/1)

  defp valid?(_), do: false
end
