defmodule Plumbline.Plugins.Reach do
  @moduledoc "Run Reach when the project declares it as a direct dependency."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: {~w(reach.check --arch), "no architecture violations"}
end
