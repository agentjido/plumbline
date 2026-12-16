defmodule Mix.Tasks.Plumbline.Step do
  use Mix.Task
  alias Plumbline.Catalog
  alias Plumbline.Practices

  @shortdoc "Run one independent Plumbline step"
  @moduledoc "Use mix plumbline --only STEP [--agent] for the configured requirements."

  @impl true
  @spec run([String.t()]) :: :ok
  def run([name, json]), do: Practices.execute(Practices.resolve(name), JSON.decode!(json), false)
  def run([name]), do: selected(name, false)
  def run(_), do: Mix.raise("Usage: mix plumbline.step STEP")

  @doc "Run the selected step with its configured requirements."
  @spec selected(String.t(), boolean()) :: :ok
  defdelegate selected(name, agent), to: Catalog, as: :focused
end
