defmodule Plumbline.Plugins.Inventory do
  @moduledoc "Select required components, package usage rules and performance test inventories."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: check([])

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    settings =
      Keyword.validate!(opts,
        components: [],
        covenants: [],
        usage_rules: false,
        load: false,
        bench: false
      )

    for key <- [:components, :covenants] do
      ids = settings[key]

      unless is_list(ids) and Enum.all?(ids, &(is_binary(&1) and String.trim(&1) != "")) do
        Mix.raise("Expected a list of names for #{key}.")
      end
    end

    for key <- [:usage_rules, :load, :bench],
        not is_boolean(settings[key]),
        do: Mix.raise("Expected a boolean for #{key}.")

    {["plumbline.inventory", JSON.encode!(Map.new(settings))],
     "component map, usage rules and performance suites"}
  end
end
