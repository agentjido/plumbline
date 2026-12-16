defmodule Plumbline.Lock do
  @moduledoc """
  Preserve accepted standards, API and behavior digests, and any coverage floor.
  Measurements read the project lock. Only an explicit write updates it for review.
  """

  alias Plumbline.Standards

  @path "test/plumbline/standard.lock"
  @legacy "plumbline.lock"

  @type t :: %{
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

      unless preserves?(local, baseline) do
        Mix.raise("Restore the approved #{@path} (#{Standards.title(baseline.through)}).")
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

  defp preserves?(nil, _), do: false

  defp preserves?(local, baseline) do
    Standards.covers?(local.through, baseline.through) and
      (local.floor || 0) >= (baseline.floor || 0) and
      Enum.all?([:api, :behavior], &(is_nil(baseline[&1]) or local[&1] == baseline[&1]))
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

  defp check_results(report, through) do
    cond do
      report.api.status == :changed ->
        {:error, "Restore the approved API tests or request review of the API change."}

      report.api.count > 0 and report.api.result != :passed ->
        {:error, "Pass the API check with mix plumbline.ci before proposing a lock."}

      report.behavior.status == :changed ->
        {:error, "Restore the approved behavior files or request maintainer review."}

      report.behavior.count > 0 and report.behavior.result != :passed ->
        {:error, "Pass the obligations check with mix plumbline.ci before proposing a lock."}

      not Enum.all?(report.failures, &Standards.advisory?(&1, report.measured)) ->
        {:error, "Resolve the required checks before proposing a lock."}

      true ->
        improvement(report, through)
    end
  end

  defp improvement(report, through) do
    minimum = if Standards.includes?(through, "coverage"), do: trunc(report.coverage)
    new_contract = report.api.status == :unprotected or report.behavior.status == :unprotected

    if through != report.protected or (minimum || 0) > (report.floor || 0) or new_contract do
      {:ok, lock(through, minimum, report.api.digest, report.behavior.digest)}
    else
      {:unchanged, "Already protected through #{Standards.title(through)}."}
    end
  end

  defp encode(lock) do
    coverage = if lock.floor, do: "coverage #{lock.floor}\n", else: ""
    contracts = for key <- [:api, :behavior], lock[key], into: "", do: "#{key} #{lock[key]}\n"
    "plumbline 1\nthrough #{lock.through}\n" <> coverage <> contracts
  end

  defp lock(through, floor, api, behavior) do
    for {key, digest} <- [api: api, behavior: behavior],
        digest,
        into: %{through: through, floor: floor},
        do: {key, digest}
  end

  defp read!(path) do
    with {:ok, body} <- File.read(path),
         ["plumbline 1", "through " <> name | rest] <- String.split(body, "\n", trim: true),
         through when not is_nil(through) <- Standards.resolve(name),
         {:ok, floor, tail} <- coverage(Standards.includes?(through, "coverage"), rest),
         {:ok, api, tail} <- digest(:api, tail),
         {:ok, behavior, []} <- digest(:behavior, tail) do
      lock(through, floor, api, behavior)
    else
      _ -> Mix.raise("Invalid or missing Plumbline lock at #{path}.")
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
