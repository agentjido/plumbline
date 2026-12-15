defmodule Plumbline.Plugins.ExDNA do
  @moduledoc "Run ExDNA when the project declares it as a direct dependency."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: {~w(ex_dna --max-clones 0), "no duplicate blocks"}
end
