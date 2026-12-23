defmodule Plumbline.Plugins.Mutation.Checkpoint do
  @moduledoc false
  alias Plumbline.Plugins.Mutation.{Matrix, Target}

  @doc "Save complete files atomically, including partial progress after each verdict."
  @spec write!(Path.t(), term()) :: :ok
  def write!(path, data) do
    File.mkdir_p!(Path.dirname(path))
    tmp = "#{path}.#{System.pid()}.#{System.unique_integer([:positive])}.tmp"

    try do
      File.write!(tmp, JSON.encode!(data))
      File.rename!(tmp, path)
    after
      File.rm(tmp)
    end
  end

  @doc "Reject stale inputs, changed case inventories and damaged or overlapping groups."
  @spec open!(map(), map(), keyword()) :: {{Path.t(), String.t()} | nil, map()}
  def open!(plan, baseline, opts) do
    if opts[:checkpoint] || opts[:resume] do
      ids = for {_, edit} <- plan.variants, edit, do: edit.id
      tests = for {suite, _} <- Target.suites(plan), do: Matrix.baseline(baseline[suite])

      key =
        Target.digest(
          {plan.fingerprint, tests, ids, plan.seed, opts[:timeout], plan.fail_fast, plan.hints}
        )

      directory!(opts[:resume], plan, baseline, Target.digest({key, inputs()}))
    else
      {nil, %{}}
    end
  end

  defp directory!(nil, plan, _, key) do
    suffix = Base.url_encode64(:crypto.strong_rand_bytes(6))
    dir = Path.rootname(plan.report) <> "-#{suffix}"
    write!(Path.join(dir, "manifest.json"), %{key: key})
    {{dir, key}, %{}}
  end

  defp directory!(dir, plan, baseline, key) do
    unless read!(Path.join(dir, "manifest.json")) == %{"key" => key},
      do: raise(ArgumentError, "Checkpoint inputs or baseline changed. Start a new run.")

    {{dir, key}, restore!(dir, key, plan, baseline)}
  end

  defp inputs do
    # Fingerprint the actual worker build and test data after the baseline compiled.
    deps = Mix.Project.deps_path()
    build = Path.dirname(Mix.Project.build_path())

    for pattern <- [
          "test/fixtures/**/*",
          "#{deps}/*/{lib,src}/**/*.{ex,erl,hrl}",
          "#{build}/test/lib/*/ebin/*.beam"
        ],
        path <- Path.wildcard(pattern),
        File.regular?(path),
        do: {path, Target.digest(File.read!(path))}
  end

  @doc false
  @spec save!({Path.t(), String.t()} | nil, [map()]) :: :ok
  def save!(nil, _), do: :ok

  def save!({dir, key}, rows) do
    path = Path.join(dir, "group-#{hd(rows)["mutation"]["id"]}.json")
    write!(path, %{rows: rows, checksum: Target.digest({key, rows})})
  end

  defp restore!(dir, key, plan, baseline) do
    variants = Map.new(tl(plan.variants), fn {_, edit} = pair -> {edit.id, pair} end)

    for path <- Path.wildcard(Path.join(dir, "group-*.json")), reduce: %{} do
      saved ->
        data = read!(path)
        rows = data["rows"]

        unless match?([_ | _], rows) and
                 Target.digest({key, rows}) == data["checksum"],
               do: raise(ArgumentError, "Corrupt checkpoint #{path}")

        Enum.reduce(rows, saved, &merge!(&1, &2, variants, plan, baseline))
    end
  end

  defp merge!(row, acc, variants, plan, baseline) do
    id = row["mutation"]["id"]

    if Map.has_key?(acc, id) or not Map.has_key?(variants, id),
      do: raise(ArgumentError, "Unknown or overlapping checkpoint entry #{inspect(id)}")

    single = %{plan | variants: [{"baseline", nil}, variants[id]]}

    Matrix.validate!(single, %{
      "fingerprint" => plan.fingerprint,
      "results" => [baseline, row],
      "verified_original" => true,
      "focused" => false
    })

    Map.put(acc, id, row)
  end

  defp read!(path) do
    with {:ok, json} <- File.read(path), {:ok, data} when is_map(data) <- JSON.decode(json) do
      data
    else
      _ -> raise ArgumentError, "Unreadable checkpoint #{path}"
    end
  end

  @doc "Use old results as scheduling hints only. A site match includes the actual change."
  @spec hints(Path.t() | nil, String.t()) :: map()
  def hints(nil, _), do: %{}

  def hints(path, name) do
    data = read!(path)

    if (data["target"] || data["component"]) != name,
      do: raise(ArgumentError, "Prior results must be for #{name}")

    rows = data["results"] || data["mutants"]

    unless is_list(rows) and Enum.all?(rows, &is_map/1),
      do: raise(ArgumentError, "Invalid prior matrix #{path}")

    for row <- rows,
        edit = row["mutation"] || row,
        is_map(edit),
        edit["operator"],
        into: %{},
        do: {site(edit), killers(row)}
  end

  defp killers(%{"killed_by" => keys}) when is_list(keys), do: Enum.filter(keys, &is_binary/1)

  defp killers(%{"exunit" => %{"tests" => cases}}) when is_list(cases),
    do: for(%{"outcome" => "failed", "key" => key} <- cases, do: key)

  defp killers(_), do: []

  @doc false
  @spec preferred(map(), map(), map()) :: String.t() | nil
  def preferred(hints, edit, baseline) do
    keys = Map.get(hints, site(edit), [])

    match =
      baseline["tests"]
      |> Enum.filter(&(&1["key"] in keys))
      |> Enum.min_by(& &1["time_us"], fn -> nil end)

    match["name"]
  end

  defp site(edit), do: Map.take(edit, ~w(at operator from to))
end
