defmodule Plumbline.Plugins.Covenant do
  @moduledoc "Run Covenant when the project declares it as a direct dependency."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: {~w(covenant.check), "all contract obligations covered"}
end
