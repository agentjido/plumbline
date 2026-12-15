defmodule Plumbline.Plugins.Credo do
  @moduledoc "Run strict Credo with the host configuration."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: check([])

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    case Keyword.validate!(opts, strict: true)[:strict] do
      true -> {~w(credo --strict), "strict"}
      false -> {~w(credo), "project defaults"}
      _ -> Mix.raise("Expected a boolean for credo strict.")
    end
  end
end
