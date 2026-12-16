defmodule Mix.Tasks.Plumbline.Climb do
  use Mix.Task

  @shortdoc "Preview the next repairs"
  @moduledoc """
  Show the protected and measured standards, available protection and up to
  five distinct actions in priority order. A proposal never uses a repair slot.

      mix plumbline.climb
      mix plumbline.climb --limit 2
      mix plumbline.climb --limit 10

  Use `--limit N` once with a positive integer. This command only reads
  saved evidence. Run `mix plumbline.ci` to refresh the measurements.
  Use `mix plumbline.lock` to preview the available protection.
  """

  @impl true
  @spec run([String.t()]) :: :ok
  def run([]), do: Mix.shell().info(Plumbline.climb())

  def run(["--limit", value]) do
    case Integer.parse(value) do
      {limit, ""} when limit > 0 -> Mix.shell().info(Plumbline.climb(limit: limit))
      _ -> usage()
    end
  end

  def run(_), do: usage()

  @spec usage() :: no_return()
  defp usage do
    Mix.raise("Usage: mix plumbline.climb [--limit N]. N must be a positive integer (default 5).")
  end
end
