defmodule Plumbline.Lock do
  @moduledoc """
  Preserve required checks, contracts and the approved coverage floor.
  Measurements read the project lock. Only an explicit write updates it for review.
  """

  alias Plumbline.Digest
  alias Plumbline.Plan
  alias Plumbline.Plugins.Obligations
  alias Plumbline.Standards

  @path "test/plumbline/standard.lock"
  @legacy "plumbline.lock"

  @type policy :: %{String.t() => String.t() | nil}
  @type t :: %{
          optional(:policy) => policy(),
          optional(:api) => String.t(),
          optional(:behavior) => String.t(),
          through: atom(),
          floor: 90..100 | nil
        }
  @type target :: String.t() | atom()

  @doc "Return the path of the project lock relative to the Mix project."
  @spec path() :: Path.t()
  def path, do: @path

  @doc "Read the local lock. CI can supply an independent approved copy."
  @spec read() :: t() | nil
  def read do
    local = local_lock()

    if path = System.get_env("PLUMBLINE_BASE_LOCK") do
      baseline = read!(path)

      changes = losses(local, baseline) ++ changes(baseline, local[:policy] || %{})

      if changes != [] do
        reason = "Restore the approved #{@path} (#{Standards.title(baseline.through)})."
        Mix.raise(Enum.join([reason | changes], "\n"))
      end
    end

    local
  end

  defp local_lock do
    case {File.exists?(@legacy), File.exists?(@path)} do
      {false, false} -> nil
      {false, true} -> read!(@path)
      {true, false} -> Mix.raise("Move #{@legacy} to #{@path} before running Plumbline.")
      {true, true} -> Mix.raise("Found both #{@legacy} and #{@path}. Reconcile them at #{@path}.")
    end
  end

  defp losses(nil, _), do: ["Missing #{@path}"]

  defp losses(local, approved) do
    standard =
      unless Standards.covers?(local.through, approved.through) do
        "Standard fell from #{Standards.title(approved.through)} to #{Standards.title(local.through)}"
      end

    contracts =
      for key <- [:api, :behavior], approved[key] != nil, local[key] != approved[key] do
        if local[key], do: "Changed #{key} contract", else: "Missing #{key} contract"
      end

    Enum.reject([standard, floor_loss(local.floor, approved.floor) | contracts], &is_nil/1)
  end

  defp floor_loss(_, nil), do: nil
  defp floor_loss(nil, _), do: "Missing coverage floor"

  defp floor_loss(value, limit) when value < limit,
    do: "Coverage floor fell from #{limit}% to #{value}%"

  defp floor_loss(_, _), do: nil

  @doc "Identify the required checks and proof files at a proposed or protected step."
  @spec policy(Plan.t(), atom() | nil) :: policy()
  def policy(plan, through) do
    priv = Application.app_dir(:plumbline, "priv") <> "/"

    for %{id: id, spec: spec} <- Plan.executions(plan),
        not Standards.advisory?(id, through),
        reduce: %{} do
      rows ->
        {settings, details} = settings(id, spec.settings)
        args = Enum.map(spec.args, &String.replace_prefix(&1, priv, "priv/"))
        digest = Digest.hash({args, spec.env, settings})
        rows |> Map.merge(details) |> Map.put("check " <> URI.encode(id), digest)
    end
  end

  defp settings("obligations", %{scope: scope, contracts: files} = settings) do
    names = Map.new(Obligations.ids(scope), &{"obligation " <> URI.encode(&1), nil})
    rows = for {path, digest} <- files, into: names, do: {"contract " <> URI.encode(path), digest}
    {Map.drop(settings, [:scope, :contracts]), rows}
  end

  # Rule names are the policy. The compiler-specific revisions belong to run evidence.
  defp settings("plumbline_credo", %{rules: rules} = settings),
    do: {%{settings | rules: Keyword.keys(rules)}, %{}}

  defp settings(_, settings), do: {settings, %{}}

  @doc "List lost protection. New checks can be added without replacing existing approvals."
  @spec changes(t() | nil, policy()) :: [String.t()]
  def changes(lock, policy) do
    for {key, value} <- Enum.sort(lock[:policy] || %{}),
        Map.fetch(policy, key) != {:ok, value} do
      if Map.has_key?(policy, key), do: "Changed #{key}", else: "Missing #{key}"
    end
  end

  @doc "Generate the candidate text for the measured standard or a smaller step."
  @spec propose(map(), target()) :: {:ok | :unchanged | :error, String.t()}
  def propose(report, target) do
    with {:ok, lock} <- candidate(report, target), do: {:ok, encode(lock)}
  end

  @doc "Calculate the exact protection available for review without writing a file."
  @spec candidate(map(), target()) :: {:ok, t()} | {:unchanged | :error, String.t()}
  def candidate(report, target \\ true)

  def candidate(%{state: :measured, measured: measured} = report, target)
      when not is_nil(measured) do
    through = if target == true, do: measured, else: Standards.resolve(target)
    protected = report.protected

    cond do
      is_nil(through) ->
        names = Enum.map_join(Standards.ordered(), ", ", &to_string(&1.id))
        {:error, "Unknown standard. Choose one of #{names}."}

      not Standards.covers?(measured, protected) ->
        {:error, "Restore protected #{Standards.title(protected)} before proposing a lock."}

      not Standards.covers?(measured, through) ->
        {:error, "Choose a standard at or below the measured #{Standards.title(measured)}."}

      not Standards.covers?(through, protected) ->
        {:error, "Choose a standard at or above the protected #{Standards.title(protected)}."}

      true ->
        check_results(report, through)
    end
  end

  def candidate(_, _),
    do: {:error, "Run mix plumbline.ci and meet the first standard before proposing a lock."}

  defp check_results(%{api: %{status: :changed}}, _),
    do: {:error, "Restore the approved API tests or request review of the API change."}

  defp check_results(report, through) do
    cond do
      report.api.count > 0 and report.api.result != :passed ->
        {:error, "Pass the API check with mix plumbline.ci before proposing a lock."}

      report.behavior.status == :changed ->
        {:error, "Restore the approved behavior files or request maintainer review."}

      report.behavior.count > 0 and report.behavior.result != :passed ->
        {:error, "Pass the obligations check with mix plumbline.ci before proposing a lock."}

      report.policy_changes != [] ->
        {:error,
         Enum.join(
           ["Restore the approved checks or request review." | report.policy_changes],
           "\n"
         )}

      not Enum.all?(
        report.failures,
        &Standards.advisory?(Map.get(report.observations, &1, &1), report.measured)
      ) ->
        {:error, "Resolve the required checks before proposing a lock."}

      true ->
        improvement(report, through)
    end
  end

  defp improvement(report, through) do
    minimum = if Standards.includes?(through, "coverage"), do: trunc(report.coverage)
    proposed = lock(through, minimum, report.api.digest, report.behavior.digest)
    proposed = Map.put(proposed, :policy, policy(report.plan, through))

    if proposed == report.lock do
      {:unchanged, "Already protected through #{Standards.title(through)}."}
    else
      {:ok, proposed}
    end
  end

  defp encode(lock) do
    coverage = if lock.floor, do: "coverage #{lock.floor}\n", else: ""
    contracts = for key <- [:api, :behavior], lock[key], into: "", do: "#{key} #{lock[key]}\n"

    rows =
      for {key, value} <- Enum.sort(lock.policy),
          into: "",
          do: String.trim_trailing("#{key} #{value}") <> "\n"

    "plumbline 2\nthrough #{lock.through}\n" <> coverage <> contracts <> rows
  end

  defp lock(through, floor, api, behavior) do
    for {key, digest} <- [api: api, behavior: behavior],
        digest,
        into: %{through: through, floor: floor},
        do: {key, digest}
  end

  defp read!(path) do
    with {:ok, body} <- File.read(path),
         ["plumbline " <> version, "through " <> name | rest] <-
           String.split(body, "\n", trim: true),
         through when not is_nil(through) <- Standards.resolve(name),
         {:ok, floor, tail} <- coverage(Standards.includes?(through, "coverage"), rest),
         {:ok, api, tail} <- digest(:api, tail),
         {:ok, behavior, tail} <- digest(:behavior, tail),
         {:ok, result} <- decode(version, tail, lock(through, floor, api, behavior)) do
      result
    else
      _ -> Mix.raise("Invalid or missing Plumbline lock at #{path}.")
    end
  end

  defp decode("1", [], lock), do: {:ok, lock}

  defp decode("2", ["check " <> _ | _] = lines, lock) do
    rows = Map.new(lines, &row/1)

    if not Map.has_key?(rows, :invalid) and map_size(rows) == length(lines) do
      {:ok, Map.put(lock, :policy, rows)}
    end
  end

  defp decode(_, _, _), do: :error

  defp row(line) do
    case Regex.run(~r/\A((?:check|contract) \S+) ([A-F0-9]{64})\z/, line) do
      [_, key, hash] -> {key, hash}
      _ -> if Regex.match?(~r/\Aobligation \S+\z/, line), do: {line, nil}, else: {:invalid, nil}
    end
  end

  defp coverage(false, rest), do: {:ok, nil, rest}

  defp coverage(true, ["coverage " <> value | rest]) do
    with {n, ""} when n in 90..100 <- Integer.parse(value), do: {:ok, n, rest}
  end

  defp coverage(true, _), do: :error

  defp digest(:api, ["api " <> value | rest]), do: validate_digest(value, rest)
  defp digest(:behavior, ["behavior " <> value | rest]), do: validate_digest(value, rest)
  defp digest(_, rest), do: {:ok, nil, rest}

  defp validate_digest(value, rest),
    do: if(Regex.match?(~r/\A[A-F0-9]{64}\z/, value), do: {:ok, value, rest}, else: :error)
end
