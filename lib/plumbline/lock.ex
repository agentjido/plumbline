defmodule Plumbline.Lock do
  @moduledoc """
  Preserve accepted standards, the API digest and any coverage floor.
  The approved file is read only. Proposals use stable standard names.
  """

  alias Plumbline.Standards

  @type t :: %{optional(:api) => String.t(), through: atom(), floor: 90..100 | nil}
  @type target :: String.t() | atom()

  @doc "Read the local lock. CI can supply an independent approved copy."
  @spec read() :: t() | nil
  def read do
    local = if File.exists?("plumbline.lock"), do: read!("plumbline.lock")

    if path = System.get_env("PLUMBLINE_BASE_LOCK") do
      baseline = read!(path)

      unless preserves?(local, baseline) do
        Mix.raise("Restore the approved plumbline.lock (#{Standards.title(baseline.through)}).")
      end
    end

    local
  end

  defp preserves?(nil, _), do: false

  defp preserves?(local, baseline) do
    Standards.covers?(local.through, baseline.through) and
      (local.floor || 0) >= (baseline.floor || 0) and
      (is_nil(baseline[:api]) or local[:api] == baseline[:api])
  end

  @doc "Generate the candidate text for the measured standard or a smaller step."
  @spec propose(map(), target()) :: {:ok, String.t()} | {:error, String.t()}
  def propose(report, target) do
    with {:ok, lock} <- candidate(report, target), do: {:ok, encode(lock)}
  end

  @doc "Calculate the exact protection available for review without writing a file."
  @spec candidate(map(), target()) :: {:ok, t()} | {:error, String.t()}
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

      not Enum.all?(report.failures, &Standards.advisory?(&1, report.measured)) ->
        {:error, "Resolve the required checks before proposing a lock."}

      true ->
        improvement(report, through)
    end
  end

  defp improvement(%{coverage: pct, protected: protected, floor: floor, api: api}, through) do
    minimum = if Standards.includes?(through, "coverage"), do: trunc(pct)

    if through != protected or (minimum || 0) > (floor || 0) or api.status == :unprotected do
      {:ok, lock(through, minimum, api.digest)}
    else
      {:error, "Already protected through #{Standards.title(through)}."}
    end
  end

  defp encode(lock) do
    coverage = if lock.floor, do: "coverage #{lock.floor}\n", else: ""
    contracts = if lock[:api], do: "api #{lock.api}\n", else: ""
    "plumbline 1\nthrough #{lock.through}\n" <> coverage <> contracts
  end

  defp lock(through, floor, nil), do: %{through: through, floor: floor}
  defp lock(through, floor, digest), do: %{through: through, floor: floor, api: digest}

  defp read!(path) do
    with {:ok, body} <- File.read(path),
         ["plumbline 1", "through " <> name | rest] <- String.split(body, "\n", trim: true),
         through when not is_nil(through) <- Standards.resolve(name),
         {:ok, floor, tail} <- coverage(Standards.includes?(through, "coverage"), rest),
         {:ok, digest} <- api(tail) do
      lock(through, floor, digest)
    else
      _ -> Mix.raise("Invalid or missing Plumbline lock at #{path}.")
    end
  end

  defp coverage(false, rest), do: {:ok, nil, rest}

  defp coverage(true, ["coverage " <> value | rest]) do
    with {n, ""} when n in 90..100 <- Integer.parse(value), do: {:ok, n, rest}
  end

  defp coverage(true, _), do: :error

  defp api([]), do: {:ok, nil}

  defp api(["api " <> digest]),
    do: if(Regex.match?(~r/\A[A-F0-9]{64}\z/, digest), do: {:ok, digest}, else: :error)

  defp api(_), do: :error
end
