defmodule Mix.Tasks.Plumbline.Climb do
  use Mix.Task
  alias Mix.Tasks.Plumbline, as: CLI

  @shortdoc "Show actionable gaps in the current project"
  @moduledoc """
  Usage: mix plumbline.climb [--fresh] [--with-llm] [--only CHECK] [--agent] [--compact] [--no-progress] [--limit N] [--github OWNER/REPO] [--help | -h]

  Reuse the latest matching local assessment. Use --fresh to run the checks again.
  Use --with-llm to include the 11 Jido reviews from saved evidence for this climb.
  Add --only llm to inspect reviews alone. Neither option starts a model.
  Use --only for a fresh, focused run that leaves the full report intact.
  Show checks in declaration order, then saved reviews. Skip blocked fixes.
  Use --limit to restrict the number of gaps. Use --agent for JSON with all measurements,
  a prompt for each gap and the verification command.
  Use --compact for JSON with the summary and gaps. Each gap includes its rule.
  A completed climb exits 0 even when requirements fail.
  """

  @impl true
  def run(args), do: CLI.run(args, :climb, @moduledoc)
end
