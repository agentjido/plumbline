defmodule Plumbline.Plugins.Mix.Dialyzer do
  @moduledoc "Run Dialyxir and list unused warning filters."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Recommendation}

  @impl true
  def check, do: Check.new!(:required, "dialyzer", equals: 0)

  @impl true
  def command, do: Command.mix(~w(dialyzer --list-unused-filters))

  @impl true
  def recommend(row),
    do:
      Recommendation.at(
        row,
        "Correct the reported type mismatch or remove the unused warning filter."
      )
end
