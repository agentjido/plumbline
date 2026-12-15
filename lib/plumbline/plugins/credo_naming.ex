defmodule Plumbline.Plugins.CredoNaming do
  @moduledoc "Selected credo_naming checks by Mirego. See docs/credo.md for credits."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :credo_naming,
     [
       CredoNaming.Check.Consistency.ModuleFilename
     ]}
  end
end
