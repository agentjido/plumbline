defmodule Plumbline.Plugins.TestEvidence do
  @moduledoc """
  Check cleanup during the ordinary test run. Compare additional ExUnit runs
  only when the project supplies fixed seeds under `:reliability`.
  """
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Config, Plugin, Runner}
  alias Plumbline.Plugins.Mix.Test
  alias Plumbline.Plugins.Mix.Test.Events
  alias Plumbline.Plugins.TestEvidence.Isolation

  @isolation "test_isolation"
  @reliability "test_reliability"
  @seed "PLUMBLINE_SEED "
  @identity ~w(file line module name parameters)

  @impl true
  def check, do: Check.new!(:required, @reliability, equals: 0)

  @doc false
  @spec checks(keyword()) :: [Check.t()]
  def checks(opts) do
    opts = Keyword.validate!(opts, isolation: false, reliability: false)
    unless is_boolean(opts[:isolation]), do: raise(ArgumentError, "expected boolean isolation")

    isolation =
      if opts[:isolation] do
        check = Check.new!(:required, @isolation, equals: 0, requires: ["test"])
        [%{check | metadata: %{provider: {Test, []}}}]
      else
        []
      end

    case opts[:reliability] do
      false when isolation != [] -> isolation
      false -> raise ArgumentError, "enable isolation or configure reliability seeds"
      settings when is_list(settings) -> isolation ++ Config.bind(__MODULE__, options!(settings))
      _ -> raise ArgumentError, "expected reliability: [seeds: [...]]"
    end
  end

  @impl true
  def options!(opts) do
    opts = Keyword.validate!(opts, [:seeds, files: []])
    seeds = opts[:seeds]

    unless is_list(seeds) and length(seeds) >= 2 and Enum.uniq(seeds) == seeds and
             Enum.all?(seeds, &(is_integer(&1) and &1 >= 0)) do
      raise ArgumentError, "expected at least two distinct nonnegative seeds"
    end

    files = opts[:files]

    unless is_list(files) and Enum.uniq(files) == files and Enum.all?(files, &test_file?/1),
      do: raise(ArgumentError, "expected distinct relative test files")

    opts
  end

  defp test_file?(path) when is_binary(path) do
    String.ends_with?(path, ".exs") and not String.starts_with?(path, "-") and
      Path.type(path) == :relative and Path.relative_to_cwd(Path.expand(path)) == path
  end

  defp test_file?(_), do: false

  @doc """
  Call once at the start of a serial test or setup. After later on_exit callbacks,
  count surviving direct children and check one application key for changes.
  Outside the isolation check no callback is registered.
  """
  @spec watch(map(), atom(), atom()) :: :ok
  def watch(%{async: false} = ctx, app, key), do: Isolation.watch(ctx, app, key)

  # Use ExUnit's actual seed to reject a test helper that overrides the requested seed.
  @doc false
  @spec init(keyword()) :: {:ok, {0, []}}
  def init(opts) do
    IO.puts("\n" <> @seed <> to_string(Keyword.fetch!(opts, :seed)))
    Events.init(opts)
  end

  @doc false
  @spec handle_cast(term(), {non_neg_integer(), [map()]}) ::
          {:noreply, {non_neg_integer(), [map()]}}
  defdelegate handle_cast(event, state), to: Events

  @impl true
  def observe([@reliability], opts) do
    seeds = Keyword.get(opts, :seeds, [])
    files = Keyword.get(opts, :files, [])
    results = Enum.map(seeds, &run(&1, files, opts[:command]))

    with [{:ok, first} | _] <- results,
         true <- Enum.all?(results, &same_cases?(&1, first)) do
      findings = differences(results, seeds, first)
      info = %{seeds: seeds, cases: map_size(first), findings: findings}
      {%{@reliability => length(findings)}, evidence: %{@reliability => info}}
    else
      _ ->
        Plugin.result(
          [@reliability],
          {:error, "Incomplete ExUnit evidence or mismatched seeds or cases."}
        )
    end
  end

  defp run(seed, files, execute) do
    cmd =
      Command.mix(
        ["test", "--seed", to_string(seed), "--formatter", inspect(__MODULE__) | files],
        :test
      )

    [{_, run}] = Runner.run([{@reliability, cmd}], :test, execute)
    actual = for @seed <> value <- String.split(run.output, ~r/\R/), do: value

    with true <- actual == [to_string(seed)],
         {:ok, [_ | _] = rows} <- Events.read(run.output),
         true <- Enum.all?(rows, &(&1["outcome"] in ["passed", "failed"])),
         true <- files == [] or MapSet.new(rows, & &1["file"]) == MapSet.new(files),
         failed? = Enum.any?(rows, &(&1["outcome"] == "failed")),
         true <- run.exit_code == if(failed?, do: 2, else: 0) do
      {:ok, Map.new(rows, &{Map.take(&1, @identity), &1["outcome"]})}
    else
      _ -> :unknown
    end
  end

  defp same_cases?({:ok, cases}, first),
    do: MapSet.new(Map.keys(cases)) == MapSet.new(Map.keys(first))

  defp same_cases?(_, _), do: false

  defp differences(results, seeds, first) do
    for id <- Enum.sort(Map.keys(first)),
        outcomes = for({:ok, cases} <- results, do: Map.fetch!(cases, id)),
        length(Enum.uniq(outcomes)) > 1 do
      Map.merge(id, %{"seeds" => seeds, "outcomes" => outcomes})
    end
  end

  @impl true
  def recommend(%{status: :unknown, fact: @isolation}),
    do:
      "Call Plumbline.Plugins.TestEvidence.watch/3 once at the start of each selected serial test."

  def recommend(%{status: :unknown}),
    do: "Check the fixed seeds, test filters and ExUnit formatter."

  def recommend(%{fact: key, evidence: %{findings: [row | _]}}) do
    "#{row["file"]}:#{row["line"]} #{step(key, row)}"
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
