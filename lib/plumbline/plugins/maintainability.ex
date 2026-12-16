defmodule Plumbline.Plugins.Maintainability do
  @moduledoc "Credo checks shipped with Plumbline for the Readable level."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :maintainability, [Plumbline.Credo.Check.Refactor.MaxFileLength]}
  end
end
