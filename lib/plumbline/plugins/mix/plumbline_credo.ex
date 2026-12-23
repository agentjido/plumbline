defmodule Plumbline.Plugins.Mix.PlumblineCredo do
  @moduledoc "Run Plumbline's local rule and curated Credo checks from direct dependencies."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command}
  alias Plumbline.Plugins.Mix.Credo

  @impl true
  def check, do: Check.new!(:required, "plumbline_credo", equals: 0)

  @impl true
  def command do
    path = Path.join(__DIR__, "plumbline_credo.exs")
    Command.mix(["credo", "--strict", "--format", "json", "--config-file", path])
  end

  @impl true
  def observe([key], opts), do: Credo.read(key, command(), opts)

  @impl true
  defdelegate recommend(row), to: Credo
end
