defmodule Mix.Tasks.Plumbline.Climb do
  use Mix.Task

  @shortdoc "Preview the next repairs or propose a stronger lock"
  @moduledoc """
  Show the protected and measured standards, available protection and up to
  five distinct actions in priority order. A proposal never uses a repair slot.

      mix plumbline.climb
      mix plumbline.climb --limit 2
      mix plumbline.climb --limit 10
      mix plumbline.climb --propose
      mix plumbline.climb --propose build

  The default preview is read-only. Use `--limit N` once with a positive
  integer. Missing values, zero, negative numbers and fractions are invalid.

  Use `--propose` alone for the highest measured standard. Supply a standard
  name for a smaller step. Only `cover/plumbline.lock.next` is written.
  A maintainer reviews and adopts the candidate separately. A proposal
  cannot lower existing protection or use stale measurements.

  Standards in order are #{Enum.map_join(Plumbline.Standards.ordered(), ", ", &to_string(&1.id))}.
  Both modes use saved evidence. Run `mix plumbline.ci` to refresh it.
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

  def run(["--propose"]), do: write(Plumbline.climb(propose: true))
  def run(["--propose", "-" <> _]), do: usage()
  def run(["--propose", name]), do: write(Plumbline.climb(propose: name))
  def run(_), do: usage()

  defp write({:ok, lock}) do
    File.write!("cover/plumbline.lock.next", lock)

    Mix.shell().info(
      "Review cover/plumbline.lock.next before adopting it as plumbline.lock.\n" <> lock
    )
  end

  defp write({:error, reason}), do: Mix.raise(reason)

  @spec usage() :: no_return()
  defp usage do
    Mix.raise(
      "Usage: mix plumbline.climb [--limit N | --propose [standard]]. N must be a positive integer (default 5)."
    )
  end
end
