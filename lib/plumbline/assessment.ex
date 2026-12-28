defmodule Plumbline.Assessment do
  @moduledoc """
  Results in declaration order. Review all drift with `climb/2`,
  including drift that a temporary exception permits in CI.
  """

  @enforce_keys [:standard, :results, :errors]
  defstruct @enforce_keys
  @type t :: %__MODULE__{standard: String.t(), results: [map()], errors: map()}

  @doc false
  @spec annotate(map(), map() | nil) :: map()
  def annotate(row, nil), do: row

  def annotate(row, item) do
    applied = row.status == :drift and not item.expired
    Map.put(row, :exception, Map.put(item, :applied, applied))
  end

  @doc """
  Whether all requirements are met, skipped here, or have an active exception
  for known drift.
  """
  @spec passed?(t()) :: boolean()
  def passed?(%__MODULE__{results: rows}) do
    Enum.all?(rows, fn
      %{review: true} -> true
      %{status: :drift, exception: %{applied: true, expired: false}} -> true
      row -> row.status in [:met, :skipped]
    end)
  end

  @doc "Whether every selected result is met. Skips and exceptions do not count as met."
  @spec met?(t()) :: boolean()
  def met?(%__MODULE__{results: rows}), do: Enum.all?(rows, &(&1.status == :met))

  @doc """
  List available checks in declaration order, followed by any reviews. Investigate
  missing evidence. Skipped checks are not gaps.
  """
  @spec climb(t(), keyword()) :: [map()]
  def climb(%__MODULE__{results: rows}, opts \\ []) do
    limit = Keyword.validate!(opts, [:limit])[:limit]

    available =
      Enum.reject(rows, &(&1.status in [:met, :skipped] or is_map_key(&1, :blocked_by)))

    {reviews, checks} = Enum.split_with(available, &match?(%{review: true}, &1))

    gaps =
      for row <- checks ++ reviews do
        if row.status == :unknown, do: Map.put(row, :action, :investigate), else: row
      end

    case limit do
      nil -> gaps
      n when is_integer(n) and n > 0 -> Enum.take(gaps, n)
      _ -> raise ArgumentError, "expected a positive limit"
    end
  end
end
