defmodule Plumbline.Plugins.Xref do
  @moduledoc "Reject compile-connected cycles."
  @behaviour Plumbline.Plugin

  alias Plumbline.Plugin.{Context, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    command = check(opts)
    {:ok, %{Spec.command(command) | settings: %{max_cycles: Keyword.get(opts, :max_cycles, 0)}}}
  end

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
