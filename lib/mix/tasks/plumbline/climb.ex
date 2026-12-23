defmodule Mix.Tasks.Plumbline.Climb do
  use Mix.Task
  alias Plumbline.Report

  @shortdoc "Preview the next repairs"
  @moduledoc """
  Show the protected and measured standards, CI verdict, available protection and up to
  five distinct actions in priority order. A proposal never uses a repair slot.

      mix plumbline.climb
      mix plumbline.climb --limit 2
      mix plumbline.climb --limit 10
      mix plumbline.climb --agent --limit 1

  Use `--limit N` once with a positive integer. This command only reads
  saved evidence. Run `mix plumbline.ci` to refresh the measurements.
  Use `mix plumbline.lock` to preview the available protection.

  Use `--agent` to read JSON. A scenario repair includes the declared
  outcome, evidence status and a focused command as an argument list.
  Only a fresh assessment can clear a CI failure.

  After a CI pass, inspect `proof_strength` for named cases. Use
  `mix plumbline.challenge ID --module MODULE` for a standalone feature.
  This advisory check runs only on request. After a proof edit, repeat
  CI and the challenge. Compare the specification and challenge set.

  Read `triage` for survivors in functions called during the proof.
  Repeat the challenge with `--control test/path_test.exs` to check
  other tests. Stop when no supported input breaks a stated outcome.
  Report the open questions. Leave survivor decisions to maintainers.
  """

  @impl true
  @spec run([String.t()]) :: :ok
  def run(["--help"]), do: IO.puts(@moduledoc)

  def run(args) do
    {agent, args} = Enum.split_with(args, &(&1 == "--agent"))
    limit = limit(args)

    case agent do
      [] -> IO.puts(Report.preview(Plumbline.Runner.report(), limit))
      [_] -> Plumbline.Runner.report() |> Report.climb(limit) |> JSON.encode!() |> IO.puts()
      _ -> usage()
    end
  end

  defp limit([]), do: 5

  defp limit(["--limit", value]) do
    case Integer.parse(value) do
      {limit, ""} when limit > 0 -> limit
      _ -> usage()
    end
  end

  defp limit(_), do: usage()

  @spec usage() :: no_return()
  defp usage do
    Mix.raise(
      "Usage: mix plumbline.climb [--agent] [--limit N]. N must be a positive integer (default 5)."
    )
  end
end
