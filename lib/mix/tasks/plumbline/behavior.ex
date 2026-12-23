defmodule Mix.Tasks.Plumbline.Behavior do
  use Mix.Task
  alias Plumbline.{Behavior, Plan}
  alias Plumbline.Behavior.Scenarios
  alias Plumbline.Plugins.Obligations

  @shortdoc "Run named behavior scenarios with ExUnit"
  @moduledoc """
  Run local scenarios without changing the evidence used by climb or CI.

      mix plumbline.behavior
      mix plumbline.behavior --feature pricing
      mix plumbline.behavior --scenario batch
      mix plumbline.behavior --feature llmdb.pricing.I1 --scenario batch --agent

  Use the feature filename without its extension or the full obligation ID.
  Use the scenario ID or the full obligation/scenario ID. Add --agent for JSON.
  """

  @impl true
  @spec run([String.t()]) :: :ok
  def run(["--help"]), do: IO.puts(@moduledoc)

  def run(args) do
    case OptionParser.parse(args, strict: [feature: :keep, scenario: :keep, agent: :boolean]) do
      {opts, [], []} ->
        if Enum.uniq_by(opts, &elem(&1, 0)) != opts, do: Mix.raise("Use each selector once.")
        scope = Obligations.for_plan(Plan.current())
        result = Scenarios.run(scope, opts)
        if opts[:agent], do: IO.puts(JSON.encode!(result)), else: show(result)
        if result.status == :fail, do: Mix.raise("Behavior failed", exit_status: 1)
        :ok

      _ ->
        Mix.raise("Usage: mix plumbline.behavior [--feature ID] [--scenario ID] [--agent]")
    end
  end

  defp show(result) do
    for row <- result.scenarios do
      source = Behavior.decisive_test(row)
      location = if source["file"], do: " at #{source["file"]}:#{source["line"]}", else: ""
      IO.puts("#{row["status"]}  #{row["id"]}#{location}")

      for test <- Map.get(row, "additional", []) do
        IO.puts("  #{test["status"]}  additional test at #{test["file"]}:#{test["line"]}")
      end

      text = row["steps"] || row["expected"]
      IO.puts("  " <> String.replace(text, "\n", "\n  "))
    end

    Enum.each(result.findings, &IO.puts/1)
    IO.puts("Scenarios  #{result.passed}/#{length(result.scenarios)} passed")
  end
end
