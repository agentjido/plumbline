defmodule Plumbline.Plugins.Mix.PlumblineCredo do
  @moduledoc "Run Plumbline's local rule and curated Credo checks from direct dependencies."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command}
  alias Plumbline.Plugins.Mix.Credo

  @impl true
  def check, do: Check.new!(:required, "plumbline_credo", equals: 0)

  @impl true
  def command, do: config("plumbline_credo.exs")

  @impl true
  def observe([key], opts) do
    cmd = if opts[:test_hygiene], do: config("test_hygiene.exs"), else: command()
    Credo.read(key, cmd, opts)
  end

  defp config(file) do
    Command.mix([
      "credo",
      "--strict",
      "--format",
      "json",
      "--config-file",
      Path.join(__DIR__, file)
    ])
  end

  @impl true
  defdelegate recommend(row), to: Credo
end
