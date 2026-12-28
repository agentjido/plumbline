defmodule Plumbline.Plugins.TestEvidence do
  @moduledoc """
  Read saved ExUnit outcomes and post-cleanup observations. Only
  `mix plumbline.capture` runs the selected files at fixed seeds.
  """
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Config, Evidence, Plugin}
  alias Plumbline.Plugins.Mix.Test.Events
  alias Plumbline.Plugins.TestEvidence.Capture

  @isolation "test_isolation"
  @reliability "test_reliability"
  @refresh "Run mix plumbline.capture to refresh the selected tests."
  @impl true
  def check, do: for(key <- [@isolation, @reliability], do: Check.new!(:goal, key, equals: 0))

  @doc false
  @spec checks(keyword()) :: [Check.t()]
  def checks(opts) do
    opts = options!(opts)
    Enum.filter(Config.bind(__MODULE__, opts), &(&1.fact in opts[:only]))
  end

  @impl true
  def options!(opts) do
    opts =
      Keyword.validate!(opts, [
        :files,
        only: [:isolation, :reliability],
        seeds: [17, 41],
        max_age: 3600
      ])

    only = opts[:only]

    unless unique?(only, &(&1 in [:isolation, :reliability])),
      do: raise(ArgumentError, "expected isolation or reliability")

    unless unique?(opts[:files], &test_file?/1),
      do: raise(ArgumentError, "expected distinct relative test files")

    unless is_integer(opts[:max_age]) and opts[:max_age] > 0,
      do: raise(ArgumentError, "expected max_age in seconds")

    opts
    |> Keyword.put(:only, Enum.map(only, &"test_#{&1}"))
    |> Keyword.put(:seeds, seeds!(only, opts[:seeds]))
  end

  defp seeds!(only, seeds) do
    unless unique?(seeds, &(is_integer(&1) and &1 >= 0)) and
             (:reliability not in only or length(seeds) >= 2),
           do:
             raise(
               ArgumentError,
               "expected distinct nonnegative seeds and at least two for reliability"
             )

    if only == [:isolation], do: Enum.take(seeds, 1), else: seeds
  end

  defp unique?(items, valid?),
    do: is_list(items) and items != [] and Enum.uniq(items) == items and Enum.all?(items, valid?)

  defp test_file?(path) when is_binary(path) do
    String.ends_with?(path, ".exs") and not String.starts_with?(path, "-") and
      Path.type(path) == :relative and Path.relative_to_cwd(Path.expand(path)) == path
  end

  defp test_file?(_), do: false

  @doc """
  Register first in a serial test or setup. After subsequent on_exit callbacks,
  count surviving direct children and check one application key for changes.
  Outside an explicit capture this returns without registering a callback.
  """
  @spec watch(map(), atom(), atom()) :: :ok
  def watch(%{async: false} = context, app, key) do
    if Capture in ExUnit.configuration()[:formatters] do
      ExUnit.Callbacks.on_exit(Capture.cleanup_callback(context, app, key))
    end

    :ok
  end

  @impl true
  def observe(keys, opts) do
    with {:ok, bytes} <- File.read(Capture.path()),
         {:ok,
          %{"version" => 1, "at" => at, "project" => project, "files" => files, "runs" => runs}} <-
           JSON.decode(bytes),
         true <- is_list(runs) and files == opts[:files] and is_integer(at),
         age = System.system_time(:second) - at,
         true <- age >= 0 and age < opts[:max_age] and project == Evidence.project_key(files) do
      keys |> Enum.map(&read(&1, runs, opts)) |> Plugin.combine()
    else
      _ ->
        Plugin.result(keys, {:error, "Missing, stale or mismatched test evidence. " <> @refresh})
    end
  rescue
    File.Error -> Plugin.result(keys, {:error, "Cannot read project inputs."})
  end

  defp read(@isolation, [first | _], opts) do
    with {:ok, cases} <- outcomes(first, hd(opts[:seeds]), opts[:files]),
         %{"cleanup" => rows} when is_list(rows) <- first,
         true <- Enum.all?(rows, &cleanup?/1),
         true <- Enum.sort(Enum.map(rows, &Capture.identity/1)) == Enum.sort(Map.keys(cases)) do
      findings = for row <- rows, row["children"] > 0 or row["env_changed"], do: row
      result(@isolation, findings)
    else
      _ -> missing(@isolation)
    end
  end

  defp read(@reliability, runs, opts) do
    seeds = opts[:seeds]
    results = Enum.zip_with(runs, seeds, &outcomes(&1, &2, opts[:files]))

    with true <- length(runs) == length(seeds),
         [{:ok, first} | _] <- results,
         true <- Enum.all?(results, &same_cases?(&1, first)) do
      findings =
        for id <- Map.keys(first),
            values = values(results, id),
            length(Enum.uniq(values)) > 1 do
          Map.merge(id, %{"seeds" => seeds, "outcomes" => values})
        end

      result(@reliability, findings)
    else
      _ -> missing(@reliability)
    end
  end

  defp read(key, _, _), do: missing(key)

  defp values(results, id), do: for({:ok, cases} <- results, do: Map.fetch!(cases, id))

  defp cleanup?(%{"children" => count, "env_changed" => changed}),
    do: is_integer(count) and count >= 0 and is_boolean(changed)

  defp cleanup?(_), do: false

  defp same_cases?({:ok, cases}, first),
    do: MapSet.new(Map.keys(cases)) == MapSet.new(Map.keys(first))

  defp same_cases?(_, _), do: false

  defp outcomes(%{"seed" => seed, "total" => total, "cases" => rows}, seed, files)
       when is_list(rows) do
    with true <- total === length(rows) and Enum.all?(rows, &valid_case?/1),
         true <- MapSet.new(rows, & &1["file"]) == MapSet.new(files),
         cases = Map.new(rows, &{Capture.identity(&1), &1["outcome"]}),
         true <- map_size(cases) == total do
      {:ok, cases}
    else
      _ -> :unknown
    end
  end

  defp outcomes(_, _, _), do: :unknown

  defp valid_case?(%{"parameters" => params, "outcome" => status} = row) do
    status in ["passed", "failed"] and (is_nil(params) or is_integer(params)) and
      Events.valid?(Map.put(row, "tags", %{}))
  end

  defp valid_case?(_), do: false

  defp missing(key),
    do: Plugin.result([key], {:error, "Incomplete #{key} evidence. " <> @refresh})

  defp result(key, findings) do
    info = %{source: "mix plumbline.capture", findings: Enum.sort(findings)}
    {%{key => length(findings)}, evidence: %{key => info}}
  end

  @impl true
  def recommend(%{status: :unknown, fact: @isolation}),
    do: "Call TestEvidence.watch/3 first in every serial test. " <> @refresh

  def recommend(%{status: :unknown}), do: "Check the files and fixed seeds. " <> @refresh

  def recommend(%{fact: key, evidence: %{findings: [row | _]}}) do
    "#{row["file"]}:#{row["line"]} #{step(key, row)} " <> @refresh
  end

  defp step(@isolation, row) do
    cond do
      row["children"] == 0 ->
        "Restore the application setting in on_exit."

      row["env_changed"] ->
        "Supervise the remaining children and restore the application setting."

      true ->
        "Supervise the remaining children or wait for their exit."
    end
  end

  defp step(@reliability, row),
    do: "Check test order and shared state with seeds #{Enum.join(row["seeds"], ", ")}."
end
