defmodule Plumbline.Plugins.Mix.Format do
  @moduledoc "Check formatting without editing files."
  @behaviour Plumbline.Plugin

  alias Plumbline.{Check, Command, Recommendation}

  @impl true
  def check, do: Check.new!("format", "format", equals: 0)

  @impl true
  def command, do: Command.mix(~w(format --check-formatted))

  @impl true
  def recommend(row),
    do: Recommendation.at(row, "Run mix format on the unformatted files and review the changes.")
end
