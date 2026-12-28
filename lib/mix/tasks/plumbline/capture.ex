defmodule Mix.Tasks.Plumbline.Capture do
  use Mix.Task
  alias Plumbline.Config
  alias Plumbline.Plugins.TestEvidence
  alias Plumbline.Plugins.TestEvidence.Capture

  @shortdoc "Save ExUnit evidence for the configured test files and seeds"
  @moduledoc """
  Run `mix plumbline.capture` to record the files and seeds in `:test_evidence`.
  A completed test failure is a valid observation. Use `mix test` for the test verdict.
  Read the observations with `mix plumbline --only test_evidence`.
  """
  @impl true
  def run([help]) when help in ["--help", "-h"], do: Mix.shell().info(@moduledoc)
  def run([]), do: capture(&System.cmd/3)
  def run(_), do: Mix.raise("Usage: mix plumbline.capture [--help]")

  @doc false
  def capture(execute) do
    providers =
      for %{metadata: %{provider: {TestEvidence, opts}}} <- Config.load!().checks,
          uniq: true,
          do: opts

    case providers do
      [opts] ->
        Capture.save!(opts, execute)
        Mix.shell().info("Saved #{length(opts[:seeds])} run(s) to #{Capture.path()}")

      _ ->
        Mix.raise("Configure one :test_evidence selection in .plumbline.exs.")
    end
  end
end
