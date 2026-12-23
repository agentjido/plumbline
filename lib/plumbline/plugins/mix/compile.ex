defmodule Plumbline.Plugins.Mix.Compile do
  @moduledoc "Treat compiler warnings as errors."
  @behaviour Plumbline.Plugin

  alias Plumbline.{Check, Command, Recommendation}

  @impl true
  def check, do: Check.new!("compile", "compile", equals: 0)

  @impl true
  def command, do: Command.mix(~w(compile --warnings-as-errors))

  @impl true
  def recommend(row), do: Recommendation.at(row, "Fix the first compiler warning or error.")
end
