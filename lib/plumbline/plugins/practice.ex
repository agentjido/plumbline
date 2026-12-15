defmodule Plumbline.Plugins.Practice do
  @moduledoc "Build one independent step from validated package requirements."
  @behaviour Plumbline.Plugin

  alias Plumbline.Standards

  @impl true
  @spec check() :: no_return()
  def check, do: Mix.raise("Select a step in .plumbline.exs.")

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    {key, rest} = Keyword.pop!(opts, :step)
    title = Keyword.fetch!(Standards.practices(), key)
    allowed = if key in [:api, :components, :obligations], do: [required: []], else: []
    ids = Keyword.get(Keyword.validate!(rest, allowed), :required, [])

    unless is_list(ids) and Enum.all?(ids, &(is_binary(&1) and String.trim(&1) != "")) do
      Mix.raise("Expected required names for #{key} in .plumbline.exs.")
    end

    {["plumbline.step", to_string(key), JSON.encode!(Enum.sort(Enum.uniq(ids)))], title}
  end
end
