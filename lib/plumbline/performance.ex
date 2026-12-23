defmodule Plumbline.Performance do
  @moduledoc false
  # Only a native, explicitly filtered test run writes timing evidence.
  alias Plumbline.{Check, Evidence, Plugin}
  alias Plumbline.Plugins.Mix.Test.Events

  @doc "Set a maximum elapsed time in milliseconds for each selected tag."
  @spec checks(keyword()) :: [Plumbline.Check.t()]
  def checks(opts) do
    opts = Keyword.validate!(opts, [:load, :bench])

    if opts == [],
      do: raise(ArgumentError, "select :load or :bench with a maximum duration in ms")

    for {tag, limit} <- opts do
      unless is_number(limit) and limit > 0,
        do: raise(ArgumentError, "expected positive milliseconds")

      check = Check.new!(:required, "performance.#{tag}", max: limit, unit: "ms")
      %{check | metadata: %{provider: {__MODULE__, []}}}
    end
  end

  @doc "Invalidate the previous timing report before the selected suite starts."
  @spec init(keyword()) :: {:ok, tuple()}
  def init(opts) do
    [tag] = Enum.filter(opts[:include], &(&1 in [:load, :bench]))
    path = path(to_string(tag))
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "")
    {:ok, {tag, path, Evidence.project_key(), []}}
  end

  @doc "Save only the selected cases when ExUnit finishes."
  @spec handle_cast(term(), tuple()) :: {:noreply, tuple()}
  def handle_cast({:test_finished, test}, {tag, path, key, rows} = state) do
    if test.tags[tag] == true do
      {:noreply, {tag, path, key, [Events.row(test) | rows]}}
    else
      {:noreply, state}
    end
  end

  def handle_cast({:suite_finished, _}, {tag, path, key, cases} = state) do
    File.write!(
      path,
      JSON.encode!(%{tag: tag, fingerprint: key, cases: cases, total: length(cases)})
    )

    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  @doc "Read the slowest passing case from each current timing report."
  @spec observe([String.t()], keyword()) :: Plumbline.Plugin.reading()
  def observe(keys, _) do
    fingerprint = Evidence.project_key()
    keys |> Enum.map(&read(&1, fingerprint)) |> Plugin.combine()
  end

  defp read("performance." <> tag = key, fingerprint) do
    with {:ok, data} <- File.read(path(tag)),
         {:ok, %{"tag" => ^tag, "fingerprint" => ^fingerprint}} <- JSON.decode(data),
         {:ok, [_ | _] = rows} <- Events.read("PLUMBLINE_EXUNIT " <> data),
         true <- Enum.all?(rows, &timed?(&1, tag)) do
      ms = Enum.max_by(rows, & &1["time_us"])["time_us"] / 1000
      {%{key => ms}, evidence: %{key => %{source: path(tag), cases: rows, max_ms: ms}}}
    else
      _ ->
        Plugin.result(
          [key],
          {:error,
           "Missing, stale or unsuccessful #{tag} run. Run #{Enum.join(command(tag), " ")}."}
        )
    end
  end

  defp timed?(row, tag),
    do:
      row["tags"][tag] == true and not dual?(row["tags"]) and row["outcome"] == "passed" and
        is_integer(row["time_us"]) and row["time_us"] > 0

  defp dual?(tags), do: tags["load"] == true and tags["bench"] == true

  defp path(tag) do
    config = Keyword.put(Mix.Project.config(), :build_per_environment, false)
    Path.join([Mix.Project.manifest_path(config), "plumbline", "#{tag}.json"])
  end

  defp command(tag),
    do: [
      "mix",
      "test",
      "--only",
      tag,
      "--formatter",
      "ExUnit.CLIFormatter",
      "--formatter",
      inspect(__MODULE__)
    ]

  @doc "Return the native command that records a new timing sample."
  @spec recommend(map()) :: {String.t(), [String.t()]}
  def recommend(%{fact: "performance." <> tag} = row) do
    step =
      row.error || "Reduce the slowest #{tag} case from #{row.actual} ms to #{row.target.max} ms."

    {step, command(tag)}
  end
end
