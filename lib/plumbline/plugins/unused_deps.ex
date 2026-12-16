defmodule Plumbline.Plugins.UnusedDeps do
  @moduledoc "Check for unused dependencies in the lock file."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: {~w(deps.unlock --check-unused), "no unused lock entries"}

  @impl true
  @spec gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil
  def gap({".plumbline.exs", nil}, _, _), do: "Enable the unused dependency check."
  def gap(_, _, _), do: nil
end
