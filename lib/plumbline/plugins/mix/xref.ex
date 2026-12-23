defmodule Plumbline.Plugins.Mix.Xref do
  @moduledoc "Check for cycles that involve compilation."
  @behaviour Plumbline.Plugin

  alias Plumbline.{Check, Command, Recommendation}

  @impl true
  def check, do: Check.new!("xref", "xref", equals: 0)

  @impl true
  def options!(opts) do
    opts = Keyword.validate!(opts, max_cycles: 0)

    unless is_integer(opts[:max_cycles]) and opts[:max_cycles] >= 0,
      do: raise(ArgumentError, "xref max_cycles must be a nonnegative integer")

    opts
  end

  @impl true
  def command(opts \\ [max_cycles: 0]) do
    Command.mix([
      "xref",
      "graph",
      "--format",
      "cycles",
      "--label",
      "compile-connected",
      "--fail-above",
      to_string(opts[:max_cycles])
    ])
  end

  @impl true
  def recommend(row),
    do:
      Recommendation.at(
        row,
        "Break the compile-connected cycle by removing a compile-time dependency."
      )
end
