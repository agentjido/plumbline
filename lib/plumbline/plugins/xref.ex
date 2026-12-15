defmodule Plumbline.Plugins.Xref do
  @moduledoc "Reject compile-connected cycles."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: check([])

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    max = Keyword.validate!(opts, max_cycles: 0)[:max_cycles]
    unless is_integer(max) and max >= 0, do: Mix.raise("Expected a nonnegative xref max_cycles.")

    policy =
      if max == 0, do: "no compile-connected cycles", else: "compile-connected cycles <= #{max}"

    args = [
      "xref",
      "graph",
      "--format",
      "cycles",
      "--label",
      "compile-connected",
      "--fail-above",
      Integer.to_string(max)
    ]

    {args, policy}
  end
end
