defmodule Plumbline.Plugins.UnusedDeps do
  @moduledoc "Check for unused dependencies in the lock file."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check do
    {~w(deps.unlock --check-unused), "no unused lock entries"}
  end
end
