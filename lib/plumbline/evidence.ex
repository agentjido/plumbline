defmodule Plumbline.Evidence do
  @moduledoc "Project input digests and local observations. CI never uses a saved pass."

  alias Plumbline.Behavior.Scenarios
  alias Plumbline.Catalog
  alias Plumbline.Contract.{Observation, Spec}
  alias Plumbline.Digest
  alias Plumbline.Lock
  alias Plumbline.Plan
  alias Plumbline.Standards

  @inputs ~w(mix.exs .*.exs config/**/* lib/**/* priv/**/* test/**/* guides/**/* examples/**/* docs/components/**/* *.md)
  @results "cover/plumbline-run.json"
  @version 3
  @package_version Mix.Project.config()[:version]

  @type manifest :: %{
          files: [{Path.t(), binary()}],
          env: [{String.t(), String.t()}],
          complete?: boolean()
        }

  @doc "Collect the same project and plugin inputs for CI, Tune and defect challenges."
  @spec manifest(Plan.t()) :: manifest()
  def manifest(plan) do
    declared = for {_, _, %Spec{inputs: inputs}} <- plan, do: inputs
    inputs = declared |> Enum.filter(&is_list/1) |> List.flatten() |> Enum.uniq()
    {env, paths} = Enum.split_with(inputs, &match?({:env, _}, &1))
    values = for {:env, name} <- env, do: {name, Digest.hash(System.get_env(name))}
    %{files: files(paths), env: Enum.sort(values), complete?: :unknown not in declared}
  end

  @doc "Digest the current inputs independently of the toolchain and lock."
  @spec snapshot(manifest()) :: String.t()
  def snapshot(inputs \\ manifest(Plan.current())), do: Digest.hash(inputs)

  @doc "Discard results if the checks, assessed inputs or approved lock changed during a run."
  @spec verify!(Plan.t(), manifest(), Lock.t() | nil, (-> Plan.t())) :: :ok
  def verify!(plan, inputs, lock, resolve \\ &Plan.current/0) do
    if resolve.() != plan or manifest(plan) != inputs or Lock.read() != lock,
      do: Mix.raise("Inputs changed during assessment. Discarded the measurements.")

    :ok
  end

  @doc "Identify the effective checks, their implementations and declared inputs."
  @spec fingerprint(Plan.t()) :: String.t() | nil
  def fingerprint(plan), do: fingerprint(plan, manifest(plan))

  @doc "Bind the resolved checks to one captured set of inputs."
  @spec fingerprint(Plan.t(), manifest()) :: String.t() | nil
  def fingerprint(_, %{complete?: false}) do
    Mix.shell().error("Cannot reuse results. A plugin could not determine its inputs.")
    nil
  end

  def fingerprint(plan, inputs) do
    Digest.hash(
      {@version, @package_version, Mix.env(), Mix.target(), System.version(),
       System.otp_release(), Mix.Project.config()[:app], Standards.ordered(),
       Catalog.revisions(plan), plan, inputs}
    )
  end

  # Lock decisions and generated reports do not change the inputs to a run.
  defp generated?("cover/" <> _), do: true

  defp generated?(path),
    do:
      path == Lock.path() or
        path in ~w(test/contracts/coverage.json test/contracts/coverage.static.json)

  defp mix_files do
    config = Mix.Project.config()
    roots = [config[:erlc_include_path] | config[:elixirc_paths] ++ config[:erlc_paths]]
    sources = Mix.Utils.extract_files(roots, ~w(ex exs erl hrl xrl yrl))
    tests = Mix.Utils.extract_files(List.wrap(config[:test_paths]), "*")
    [config[:lockfile], config[:config_path] | sources ++ tests]
  end

  # A first run can create Dialyxir tables inside priv/. Exclude only those
  # outputs from project discovery. An explicit plugin input still counts.
  defp project_files do
    caches =
      for {path, _} <- Dialyxir.Project.plts_list([]),
          file = Path.relative_to_cwd(Path.expand(path)),
          String.starts_with?(file, "priv/"),
          Path.extname(file) == ".plt",
          suffix <- ["", ".hash"],
          do: file <> suffix

    Enum.flat_map(@inputs, &Path.wildcard(&1, match_dot: true)) -- caches
  end

  defp files(inputs) do
    paths =
      Enum.flat_map(Enum.uniq(inputs), fn
        {:path, file} -> [file]
        {:glob, pattern} -> Path.wildcard(pattern, match_dot: true)
      end)

    root = File.cwd!()
    priv = Path.relative_to(Application.app_dir(:plumbline, "priv"), root, force: true)

    unique =
      (paths ++ project_files() ++ mix_files())
      |> Enum.map(&Path.relative_to(&1, root, force: true))
      |> Enum.uniq()

    # The same packaged inputs live in different build paths in dev and test.
    for path <- unique, not generated?(path), File.regular?(path) do
      name = String.replace_prefix(path, priv <> "/", "$plumbline/priv/")
      {name, :crypto.hash(:sha256, File.read!(path))}
    end
    |> Enum.sort()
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
        not valid_cases?(plan, results) -> {:unmeasured, []}
        ids == Enum.sort(Enum.map(Plan.executions(plan), & &1.id)) -> {:measured, results}
        true -> {:unmeasured, []}
      end
    else
      _ -> {:unmeasured, []}
    end
  end

  defp valid_cases?(plan, results) do
    case List.keyfind(plan, :obligations, 0) do
      {_, _, %{result_file: {_, :required}, settings: %{scope: scope}}} ->
        row = Enum.find(results, &(&1.id == "obligations"))

        row != nil and
          Scenarios.valid?(scope, Map.get(row, :cases, []), row.exit_code, row.metrics)

      _ ->
        true
    end
  end

  defp row(id, %{"exit_code" => code, "metrics" => metrics, "findings" => findings} = saved) do
    row = %{id: id, exit_code: code, metrics: metrics, findings: findings}

    if id == "obligations" and is_list(saved["cases"]),
      do: Map.put(row, :cases, saved["cases"]),
      else: row
  end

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
