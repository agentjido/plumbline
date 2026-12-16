defmodule Plumbline.Evidence do
  @moduledoc "Project input digests and local observations. CI never uses a saved pass."

  alias Plumbline.Catalog
  alias Plumbline.Contract.{Observation, Spec}
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Standards

  @inputs ~w(mix.exs mix.lock .*.exs config/**/* lib/**/* priv/**/* test/**/* maintainer/lib/**/* guides/**/* examples/**/* docs/components/**/* *.md)
  @results "cover/plumbline-run.json"
  @version 3
  @package_version Mix.Project.config()[:version]

  @doc "Digest the assessed project files independently of the toolchain and lock."
  @spec snapshot() :: String.t()
  def snapshot, do: digest(files([]))

  @doc "Digest a value without depending on map insertion order."
  @spec digest(term()) :: String.t()
  def digest(value) do
    value
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16()
  end

  @doc "Identify the effective checks, their implementations and declared inputs."
  @spec fingerprint(Plan.t()) :: String.t() | nil
  def fingerprint(plan) do
    declared = for {_, _, %Spec{inputs: inputs}} <- plan, do: inputs

    if :unknown in declared do
      Mix.shell().error("Cannot reuse results. A plugin could not determine its inputs.")
      nil
    else
      inputs = declared |> Enum.reject(&(&1 == :project)) |> List.flatten() |> Enum.uniq()
      {env, paths} = Enum.split_with(inputs, &match?({:env, _}, &1))
      values = for {:env, name} <- env, do: {name, System.get_env(name)}
      files = files(paths)

      data =
        {@version, @package_version, Mix.env(), Mix.target(), System.version(),
         System.otp_release(), Mix.Project.config()[:app], Standards.ordered(),
         Catalog.revisions(plan), plan, files, values}

      digest(data)
    end
  end

  # Lock decisions and generated reports do not change the inputs to a run.
  defp generated?("cover/" <> _), do: true

  defp generated?(path),
    do:
      path == Lock.path() or
        path in ~w(test/contracts/coverage.json test/contracts/coverage.static.json)

  defp files(paths) do
    inputs = paths ++ Enum.map(@inputs, &{:glob, &1})

    paths =
      Enum.flat_map(Enum.uniq(inputs), fn
        {:path, file} -> [file]
        {:glob, pattern} -> Path.wildcard(pattern, match_dot: true)
      end)

    unique = paths |> Enum.map(&Path.expand/1) |> Enum.uniq() |> Enum.sort()

    for file <- unique,
        path = Path.relative_to_cwd(file),
        not generated?(path),
        File.regular?(path) do
      {path, :crypto.hash(:sha256, File.read!(path))}
    end
  end

  @doc "Record the measurements of this run, including failed checks."
  @spec save(String.t() | nil, [Observation.result()]) :: :ok
  def save(key, results) do
    File.mkdir_p!("cover")
    rows = Map.new(results, fn row -> {row.id, Map.delete(row, :id)} end)
    data = %{version: @version, key: key, order: Enum.map(results, & &1.id), observations: rows}

    # Concurrent readers must see one complete assessment.
    tmp = @results <> "." <> Base.encode16(:crypto.strong_rand_bytes(16))

    try do
      File.write!(tmp, JSON.encode!(data), [:exclusive])
      File.rename!(tmp, @results)
    after
      File.rm(tmp)
    end
  end

  @type measurement :: {:measured | :stale, [Observation.result()]} | {:unmeasured, []}

  @doc "Read one complete run. Only matching inputs can supply current observations."
  @spec read(Plan.t()) :: measurement()
  def read(plan) do
    with {:ok, text} <- File.read(@results),
         {:ok, %{"version" => @version, "key" => key} = data} when is_binary(key) or is_nil(key) <-
           JSON.decode(text),
         [_ | _] = order <- data["order"],
         rows when is_map(rows) <- data["observations"],
         ids = Enum.sort(order),
         true <- ids == Enum.sort(Map.keys(rows)),
         results = Enum.map(order, &row(&1, rows[&1])),
         true <- Enum.all?(results, &valid?/1) do
      cond do
        is_nil(key) or key != fingerprint(plan) -> {:stale, results}
        ids == Enum.sort(Enum.map(Plan.executions(plan), & &1.id)) -> {:measured, results}
        true -> {:unmeasured, []}
      end
    else
      _ -> {:unmeasured, []}
    end
  end

  defp row(id, %{"exit_code" => code, "metrics" => metrics, "findings" => findings}),
    do: %{id: id, exit_code: code, metrics: metrics, findings: findings}

  defp row(_, _), do: nil

  defp valid?(result) do
    {id, metric} = Standards.floor_metric()
    Observation.valid?(result) and (result.id != id or valid_percent?(result, metric))
  end

  defp valid_percent?(result, metric) do
    case Map.fetch(result.metrics, metric) do
      :error -> result.exit_code != 0
      {:ok, percent} -> is_number(percent) and percent >= 0 and percent <= 100
    end
  end
end
