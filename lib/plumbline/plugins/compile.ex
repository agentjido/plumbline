defmodule Plumbline.Plugins.Compile do
  @moduledoc "Treat compiler warnings as errors."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check do
    {~w(compile --warnings-as-errors), "no compiler warnings"}
  end
end
