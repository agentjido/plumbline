defmodule Mix.Tasks.Plumbline.Coverage do
  @moduledoc false
  use Mix.Task
  alias Plumbline.API

  @impl true
  @spec run([String.t()]) :: :ok
  def run(args), do: run(args, &Mix.Task.run/2)

  @doc false
  @spec run([String.t()], function()) :: :ok
  def run([value], runner), do: measure(value, runner, Mix.Tasks.Test.Coverage)
  def run([value, "--detail"], runner), do: measure(value, runner, Plumbline.CoverageReport)
  def run(_, _), do: Mix.raise("Run coverage through mix plumbline.ci.")

  defp measure(value, runner, tool) do
    unless Mix.env() == :test, do: Mix.raise("Run coverage through mix plumbline.ci.")

    case Float.parse(value) do
      {threshold, ""} when threshold >= 0 and threshold <= 100 ->
        run_tests(threshold, runner, tool)

      _ ->
        Mix.raise("Invalid coverage threshold.")
    end
  end

  defp run_tests(threshold, runner, tool) do
    original = Mix.Project.config()[:test_coverage]
    # Mix accepts the summary threshold through project configuration only.
    opts =
      Keyword.merge(original || [],
        tool: tool,
        export: nil,
        summary: [threshold: threshold]
      )

    try do
      Mix.ProjectStack.merge_config(test_coverage: opts)
      # Exclude only contracts that the separate API check runs.
      filters =
        Enum.flat_map(API.files(), fn {path, _} -> ["--exclude", "plumbline_api:#{path}"] end)

      runner.("test", ["--cover" | filters])
      :ok
    after
      Mix.ProjectStack.merge_config(test_coverage: original)
    end
  end
end
