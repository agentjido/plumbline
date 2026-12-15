defmodule Plumbline.Climb do
  @moduledoc "Show available protection separately from the next batch of repairs."

  alias Plumbline.Ladder
  alias Plumbline.Lock
  alias Plumbline.Standards

  @doc "Preview a round from saved evidence without changing the lock."
  @spec preview(Ladder.report(), pos_integer()) :: String.t()
  def preview(report, limit \\ 5) when is_integer(limit) and limit > 0 do
    [
      "Protected  #{protected(report)}",
      "Measured   #{measured(report)}",
      available(report),
      "",
      repairs(report.suggestions, limit)
    ]
    |> Enum.join("\n")
  end

  @doc "Describe the approved standard, API protection and coverage floor."
  @spec protected(Ladder.report()) :: String.t()
  def protected(report) do
    api = report.api.status in [:protected, :changed]
    protection(report.protected, api, report.floor)
  end

  @doc "Describe the last matching measurement."
  @spec measured(Ladder.report()) :: String.t()
  def measured(%{state: state}) when state != :measured, do: to_string(state)
  def measured(report), do: Standards.title(report.measured) <> coverage(report.coverage)

  @doc "Show the same candidate that the proposal command can write."
  @spec available(Ladder.report()) :: String.t()
  def available(report) do
    case Lock.candidate(report) do
      {:ok, lock} ->
        summary = protection(lock.through, Map.has_key?(lock, :api), lock.floor)
        "Available  #{summary} · mix plumbline.climb --propose"

      {:error, _} ->
        "Available  none"
    end
  end

  defp protection(through, api, floor) do
    Standards.title(through) <> if(api, do: " + API", else: "") <> coverage(floor)
  end

  defp coverage(nil), do: ""
  defp coverage(pct), do: " · #{pct}% coverage"

  defp repairs([], _), do: "No repairs needed."

  defp repairs(actions, limit) do
    batch = Enum.take(actions, limit)
    rows = Enum.with_index(batch, fn action, index -> "  #{index + 1}. #{action}" end)
    Enum.join(["Next repairs (#{length(batch)} of #{length(actions)})" | rows], "\n")
  end
end
