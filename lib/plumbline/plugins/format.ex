defmodule Plumbline.Plugins.Format do
  @moduledoc "Check formatting without editing files."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check do
    {~w(format --check-formatted), "project formatter and plugins"}
  end
end
