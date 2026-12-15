defmodule Mix.Tasks.Plumbline.Api.Check do
  @moduledoc false
  use Mix.Task

  @impl true
  @spec run([String.t()]) :: :ok
  def run(paths), do: run(paths, &Mix.Task.run/2)

  @doc false
  @spec run([String.t()], function()) :: :ok
  def run([_ | _] = paths, runner) do
    unless Mix.env() == :test, do: Mix.raise("Run API checks through mix plumbline.ci.")

    ExUnit.start(autorun: false)
    callbacks = ExUnit.configuration()[:after_suite]
    owner = self()
    ref = make_ref()

    try do
      ExUnit.after_suite(&send(owner, {ref, &1}))
      runner.("test", ["--only", "plumbline_api" | paths])
      verify!(ref, length(paths))
    after
      ExUnit.configure(after_suite: callbacks)
    end
  end

  def run(_, _), do: Mix.raise("Run API checks through mix plumbline.ci.")

  # The suite runs in another process. An alias that skips ExUnit has no result.
  defp verify!(ref, files) do
    receive do
      {^ref, stats} when stats.skipped > 0 or stats.total - stats.excluded < files ->
        Mix.raise("Run every public_api test. Check skipped tests and empty API files.")

      {^ref, _} ->
        :ok
    after
      0 -> Mix.raise("No API test result. Check the project's test alias.")
    end
  end
end
