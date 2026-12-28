defmodule Plumbline.Plugins.TestEvidence.Capture do
  @moduledoc false
  alias Plumbline.{Command, Evidence, Runner}
  alias Plumbline.Plugins.Mix.Test.Events

  @seed "PLUMBLINE_SEED "
  @cleanup "PLUMBLINE_CLEANUP "
  @id ~w(file line module name parameters)

  # This formatter is only installed by the explicit capture command.
  @spec init(keyword()) :: {:ok, {0, []}}
  def init(opts) do
    IO.puts("\n" <> @seed <> to_string(Keyword.fetch!(opts, :seed)))
    Events.init(opts)
  end

  @spec handle_cast(term(), {non_neg_integer(), [map()]}) ::
          {:noreply, {non_neg_integer(), [map()]}}
  defdelegate handle_cast(event, state), to: Events

  @spec identity(map()) :: map()
  def identity(row), do: Map.take(row, @id)

  @spec cleanup_callback(map(), atom(), atom()) :: (-> :ok)
  def cleanup_callback(ctx, app, key) do
    owner = self()
    before = Application.fetch_env(app, key)

    fn ->
      children = Enum.count(Process.list(), &(Process.info(&1, :parent) == {:parent, owner}))

      record = %{
        file: Path.relative_to_cwd(ctx.file),
        line: ctx.line,
        module: inspect(ctx.module),
        name: Atom.to_string(ctx.test),
        parameters: nil,
        children: children,
        env_changed: before !== Application.fetch_env(app, key)
      }

      IO.puts("\n" <> @cleanup <> JSON.encode!(record))
    end
  end

  @spec path() :: Path.t()
  def path, do: Path.join(Evidence.directory(), "test_evidence.json")

  @spec save!(keyword(), Runner.executor()) :: :ok
  def save!(opts, execute) do
    project = Evidence.project_key(opts[:files])
    at = System.system_time(:second)

    runs =
      for seed <- opts[:seeds] do
        cmd =
          Command.mix(
            [
              "test",
              "--seed",
              to_string(seed),
              "--formatter",
              inspect(__MODULE__) | opts[:files]
            ],
            :test
          )

        [{_, run}] = Runner.run([{"test", cmd}], :test, execute)
        extract(run, seed)
      end

    # Replace old results even if one command failed to produce a suite.
    data = %{version: 1, project: project, at: at, files: opts[:files], runs: runs}
    File.mkdir_p!(Path.dirname(path()))
    temp = path() <> ".#{System.pid()}.tmp"
    File.write!(temp, JSON.encode!(data))
    File.rename!(temp, path())

    if project != Evidence.project_key(opts[:files]),
      do: Mix.raise("Project inputs changed during capture.")

    if nil in runs, do: Mix.raise("Incomplete ExUnit run. Check the selected files and seeds.")
    :ok
  end

  defp extract(run, seed) do
    lines = String.split(run.output, ~r/\R/)
    seeds = for @seed <> value <- lines, do: value

    with true <- seeds == [to_string(seed)],
         {:ok, rows} <- Events.read(run.output),
         failed? = Enum.any?(rows, &(&1["outcome"] == "failed")),
         true <- run.exit_code == if(failed?, do: 2, else: 0) do
      cases = Enum.map(rows, &Map.take(&1, ["outcome" | @id]))
      cleanup = for @cleanup <> json <- lines, do: cleanup(json)
      %{seed: seed, total: length(cases), cases: cases, cleanup: cleanup}
    else
      _ -> nil
    end
  end

  defp cleanup(json) do
    case JSON.decode(json) do
      {:ok, row} when is_map(row) -> Map.take(row, ["children", "env_changed" | @id])
      _ -> nil
    end
  end
end
