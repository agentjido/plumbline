defmodule Plumbline.Plugins.TestEvidence.Isolation do
  @moduledoc false
  # This additional formatter lives for one ExUnit run. Only watched tests
  # register a pending observation. Other tests need no setup changes.
  alias Plumbline.Plugin

  @prefix "PLUMBLINE_ISOLATION "
  @identity ~w(file line module name parameters)

  @spec init(keyword()) :: {:ok, atom()}
  def init(_opts) do
    {:ok, :ets.new(__MODULE__, [:named_table, :public, :set])}
  end

  @spec handle_cast(term(), atom()) :: {:noreply, atom()}
  def handle_cast({:suite_finished, _}, table) do
    rows = for {_, row} <- :ets.tab2list(table), do: row
    IO.puts("\n" <> @prefix <> JSON.encode!(rows))
    {:noreply, table}
  end

  def handle_cast(_, table), do: {:noreply, table}

  @spec watch(map(), atom(), atom()) :: :ok
  def watch(ctx, app, key) do
    if :ets.whereis(__MODULE__) != :undefined do
      owner = self()
      before = Application.fetch_env(app, key)
      ref = make_ref()
      :ets.insert(__MODULE__, {ref, :pending})

      ExUnit.Callbacks.on_exit(fn ->
        children = Enum.count(Process.list(), &(Process.info(&1, :parent) == {:parent, owner}))

        row = %{
          file: Path.relative_to_cwd(ctx.file),
          line: ctx.line,
          module: inspect(ctx.module),
          name: Atom.to_string(ctx.test),
          parameters: nil,
          children: children,
          env_changed: before !== Application.fetch_env(app, key)
        }

        :ets.insert(__MODULE__, {ref, row})
      end)
    end

    :ok
  end

  @spec measure(String.t(), [map()]) :: Plugin.reading()
  def measure(output, cases) do
    ids = MapSet.new(cases, &Map.take(&1, @identity))

    with [json] <- for(@prefix <> json <- String.split(output, ~r/\R/), do: json),
         {:ok, [_ | _] = rows} <- JSON.decode(json),
         true <- Enum.all?(rows, &valid?(&1, ids)),
         true <- MapSet.size(MapSet.new(rows, &Map.take(&1, @identity))) == length(rows) do
      findings = for row <- rows, row["children"] > 0 or row["env_changed"], do: row
      info = %{watched: length(rows), findings: Enum.sort(findings)}
      {%{"test_isolation" => length(findings)}, evidence: %{"test_isolation" => info}}
    else
      _ ->
        Plugin.result(["test_isolation"], {:error, "Missing or incomplete cleanup observations."})
    end
  end

  defp valid?(%{"children" => count, "env_changed" => changed} = row, ids),
    do:
      is_integer(count) and count >= 0 and is_boolean(changed) and
        MapSet.member?(ids, Map.take(row, @identity))

  defp valid?(_, _), do: false
end
