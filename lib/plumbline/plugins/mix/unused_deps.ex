defmodule Plumbline.Plugins.Mix.UnusedDeps do
  @moduledoc "Check the lockfile for unused dependencies."
  @behaviour Plumbline.Plugin

  alias Plumbline.{Check, Command, Recommendation}

  @impl true
  def check, do: Check.new!("deps.unlock", "deps.unlock", equals: 0)

  @impl true
  def command, do: Command.mix(~w(deps.unlock --check-unused))

  @impl true
  def recommend(row),
    do:
      Recommendation.at(
        row,
        "Review unused entries in mix.lock with mix deps.unlock --check-unused."
      )
end
