defmodule Plumbline.Plugins.Dialyzer do
  @moduledoc "Check types with Dialyxir."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check do
    {~w(dialyzer --list-unused-filters), "type analysis, list unused filters"}
  end
end
