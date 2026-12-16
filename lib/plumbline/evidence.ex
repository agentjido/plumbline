defmodule Plumbline.Evidence do
  @moduledoc "Local CI observations for read-only reports. CI never uses these to pass a check."

  alias Plumbline.Catalog
  alias Plumbline.Plan
  alias Plumbline.Plugin.{Observation, Spec}
  alias Plumbline.Standards

  @results "cover/plumbline-run.json"
  @version 3
  @package_version Mix.Project.config()[:version]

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
      files = files(paths ++ Catalog.inputs())

      data =
        {@version, @package_version, Mix.env(), Mix.target(), System.version(),
         System.otp_release(), Mix.Project.config()[:app], Standards.ordered(),
         Catalog.revisions(plan), plan, files, values}

      :crypto.hash(:sha256, :erlang.term_to_binary(data, [:deterministic])) |> Base.encode16()
    end
  end

  defp files(inputs) do
    paths =
      Enum.flat_map(Enum.uniq(inputs), fn
        {:path, file} -> [file]
        {:glob, pattern} -> Path.wildcard(pattern, match_dot: true)
      end)

    unique = paths |> Enum.map(&Path.expand/1) |> Enum.uniq() |> Enum.sort()

    for file <- unique,
        path = Path.relative_to_cwd(file),
        not Catalog.generated?(path),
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

  @type measurement :: {:measured | :stale | :unmeasured, [Observation.result()]}

  @doc "Use only a complete, validated set of observations for the same inputs."
  @spec read(Plan.t()) :: measurement()
  def read(plan) do
    with {:ok, text} <- File.read(@results),
         {:ok, %{"version" => @version, "key" => key, "order" => order, "observations" => rows}}
         when is_list(order) and is_map(rows) <- JSON.decode(text) do
      if is_binary(key) and key == fingerprint(plan),
        do: restore(plan, order, rows),
        else: {:stale, []}
    else
      _ -> {:unmeasured, []}
    end
  end

  defp restore(plan, order, rows) do
    expected = plan |> Plan.executions() |> Enum.map(& &1.id) |> Enum.sort()
    results = Enum.map(order, &row(&1, rows[&1]))

    if expected != [] and Enum.sort(order) == expected and
         Enum.sort(Map.keys(rows)) == expected and Enum.all?(results, &valid?/1) do
      {:measured, results}
    else
      {:unmeasured, []}
    end
  end

  defp row(id, %{"exit_code" => code, "metrics" => metrics, "findings" => findings}),
    do: %{id: id, exit_code: code, metrics: metrics, findings: findings}

  defp row(_, _), do: nil

  defp valid?(result), do: Observation.valid?(result) and Standards.valid_result?(result)
end
