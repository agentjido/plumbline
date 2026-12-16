defmodule Plumbline.Plugins.Inventory do
  @moduledoc "Select required components, package usage rules and performance test inventories."
  @behaviour Plumbline.Plugin

  alias Plumbline.Plugin.{Context, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    settings = settings(opts)
    {:ok, %{Spec.command(command(settings)) | inputs: pages(), settings: settings}}
  end

  @doc "Track linked pages literally, including paths that contain glob characters."
  @spec pages() :: [Spec.input()]
  def pages, do: Enum.map(Plumbline.Inventory.component_pages(), &{:path, &1})

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: check([])

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts), do: command(settings(opts))

  defp settings(opts) do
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

    Map.new(settings, fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp command(settings) do
    {["plumbline.inventory", JSON.encode!(settings)],
     "component map, usage rules and performance suites"}
  end
end
