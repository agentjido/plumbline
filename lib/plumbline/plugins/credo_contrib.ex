defmodule Plumbline.Plugins.CredoContrib do
  @moduledoc "Selected credo_contrib checks by Christian Wesselhoeft. See docs/credo.md for credits."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :credo_contrib,
     [
       CredoContrib.Check.EmptyDocString,
       CredoContrib.Check.WithBareVariableMatch,
       CredoContrib.Check.PublicPrivateFunctionName
     ]}
  end
end
