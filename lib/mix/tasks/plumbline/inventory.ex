defmodule Mix.Tasks.Plumbline.Inventory do
  use Mix.Task
  alias Plumbline.Plugins.Inventory

  @shortdoc "Check component, usage and performance inventories"
  @moduledoc "Read the project inventory using the same settings as Plumbline CI."

  @impl true
  @spec run([String.t()]) :: :ok
  def run([]) do
    case List.keyfind(Plumbline.Plan.current(), :inventory, 0) do
      {_, _, %{settings: settings}} -> verify(settings)
      _ -> Mix.raise("Enable inventory in .plumbline.exs first.")
    end
  end

  def run([json]), do: verify(JSON.decode!(json))
  def run(_), do: Mix.raise("Usage: mix plumbline.inventory")

  defp verify(settings) do
    case Inventory.assess(settings, Mix.Project.config()[:package][:files]) do
      [] -> Mix.shell().info("Inventory passed.")
      issues -> Mix.raise(Enum.join(issues, "\n"))
    end
  end
end
