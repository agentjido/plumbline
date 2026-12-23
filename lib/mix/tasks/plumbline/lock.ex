defmodule Mix.Tasks.Plumbline.Lock do
  use Mix.Task

  alias Plumbline.Lock
  alias Plumbline.Report

  @shortdoc "Preview or write the project lock for review"
  @moduledoc """
  Preview the lock available from the last matching assessment.
  Only `--write` updates `test/plumbline/standard.lock` in the working tree.

      mix plumbline.lock
      mix plumbline.lock --write
      mix plumbline.lock --through readable
      mix plumbline.lock --through readable --write

  Run `mix plumbline.ci` first. The default target is the highest measured
  standard. A lower target must preserve existing protection. Review the
  changes in Git. CI can check them against a trusted `PLUMBLINE_BASE_LOCK`.
  """

  @impl true
  @spec run([String.t()]) :: :ok
  def run([]), do: review(true, false)
  def run(["--write"]), do: review(true, true)
  def run(["--through", name]), do: review(name, false)
  def run(["--through", name, "--write"]), do: review(name, true)
  def run(["--write", "--through", name]), do: review(name, true)
  def run(_), do: usage()

  defp review("-" <> _, _), do: usage()

  defp review(target, write?) do
    report = Plumbline.Runner.report()

    case Lock.propose(report, target) do
      {:ok, content} ->
        if write?, do: write!(content)
        label = if write?, do: "Wrote", else: "Proposed"
        Mix.shell().info("#{Report.levels(report)}\n#{label} #{Lock.path()}\n#{content}")

      {:unchanged, message} ->
        Mix.shell().info(message)

      {:error, reason} ->
        Mix.raise(reason)
    end
  end

  # Readers must see either the previous lock or the complete new file.
  defp write!(content) do
    path = Lock.path()
    File.mkdir_p!(Path.dirname(path))
    tmp = path <> "." <> Base.encode16(:crypto.strong_rand_bytes(16))

    try do
      File.write!(tmp, content, [:exclusive])
      File.rename!(tmp, path)
    after
      File.rm(tmp)
    end
  end

  @spec usage() :: no_return()
  defp usage, do: Mix.raise("Usage: mix plumbline.lock [--through STANDARD] [--write]")
end
