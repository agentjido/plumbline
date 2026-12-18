defmodule Mix.Tasks.Plumbline.Coverage do
  @moduledoc false
  use Mix.Task
  alias Plumbline.API
  alias Plumbline.Plugins.Coverage

  @impl true
  @spec run([String.t()]) :: :ok
  def run(args), do: run(args, &Mix.Task.run/2)

  @doc false
  @spec run([String.t()], function()) :: :ok
  def run([value], runner), do: measure(value, runner, Mix.Tasks.Test.Coverage)
  def run([value, "--detail"], runner), do: measure(value, runner, Coverage)
  def run(_, _), do: Mix.raise("Run coverage through mix plumbline.ci.")

  # Mix has captured the measurement options. Restore the project's own
  # settings before the application, test helper and tests inspect them.
  @doc false
  @spec start(String.t(), keyword()) :: (-> term())
  def start(path, opts) do
    {{original, tool}, opts} = Keyword.pop!(opts, :plumbline)
    Mix.ProjectStack.merge_config(test_coverage: original)
    # Mix can return the threshold exit code even when ExUnit failed.
    ExUnit.after_suite(fn %{failures: count} ->
      if count > 0, do: IO.puts("\nPLUMBLINE_TEST_FAILURES #{count}")
    end)

    tool.start(path, Keyword.put(opts, :tool, tool))
  end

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
        tool: __MODULE__,
        plumbline: {original, tool},
        export: nil,
        summary: [threshold: threshold]
      )

    try do
      Mix.ProjectStack.merge_config(test_coverage: opts)
      # Exclude only contracts that the separate API check runs.
      filters =
        Enum.flat_map(API.files(), fn {path, _} -> ["--exclude", "plumbline_api:#{path}"] end)

      runner.("test", ["--cover", "--seed", "0" | filters])
      :ok
    after
      Mix.ProjectStack.merge_config(test_coverage: original)
    end
  end
end
