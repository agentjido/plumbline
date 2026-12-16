defmodule Mix.Tasks.Plumbline.Step do
  use Mix.Task
  alias Plumbline.Catalog

  @shortdoc "Run one independent Plumbline step"
  @moduledoc "Use mix plumbline --only STEP [--agent] for the configured requirements."

  @impl true
  @spec run([String.t()]) :: :ok
  def run([name, json]), do: Catalog.step(name, JSON.decode!(json))
  def run([name]), do: selected(name, false)
  def run(_), do: Mix.raise("Usage: mix plumbline.step STEP")

  @doc "Run the selected step with its configured requirements."
  @spec selected(String.t(), boolean()) :: :ok
  def selected(name, agent), do: Catalog.focused(name, agent, Plumbline.Plan.current())
end
