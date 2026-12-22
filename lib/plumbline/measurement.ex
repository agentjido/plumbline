defmodule Plumbline.Measurement do
  @moduledoc """
  Compare a scalar observation with one rule. Every input is an argument.
  A rule has `equals`, numeric `min` and `max` bounds, or a `direction` that
  requires strict improvement over a previous value. A missing value or a type
  mismatch is `:unknown`. It never counts as met.
  """

  @type rule :: %{
          optional(:min) => number(),
          optional(:max) => number(),
          optional(:equals) => boolean() | number() | String.t(),
          optional(:direction) => :minimize | :maximize
        }
  @type result :: %{
          status: :met | :drift | :unknown,
          gap: number() | nil,
          reason: atom() | nil
        }

  @doc """
  Compare a value or a map with `actual` and `previous` values.
  The gap is the distance to the permitted interval. Other rules have no gap.
  """
  @spec evaluate(term(), rule()) :: result()
  def evaluate(sample, rule) do
    validate!(rule)
    sample = if is_map(sample), do: sample, else: %{actual: sample}
    {status, gap, reason} = compare(sample[:actual], sample[:previous], rule)
    %{status: status, gap: round_gap(gap), reason: reason}
  end

  defp validate!(%{direction: d} = rule)
       when map_size(rule) == 1 and d in [:minimize, :maximize],
       do: :ok

  defp validate!(%{equals: v} = rule)
       when map_size(rule) == 1 and (is_boolean(v) or is_number(v) or is_binary(v)),
       do: :ok

  defp validate!(%{min: min, max: max} = rule)
       when map_size(rule) == 2 and is_number(min) and is_number(max) and min <= max,
       do: :ok

  defp validate!(%{min: min} = rule) when map_size(rule) == 1 and is_number(min), do: :ok
  defp validate!(%{max: max} = rule) when map_size(rule) == 1 and is_number(max), do: :ok

  defp validate!(rule),
    do: raise(ArgumentError, "invalid measurement rule #{inspect(rule)}")

  defp compare(nil, _, _), do: {:unknown, nil, :missing_evidence}

  defp compare(actual, previous, %{direction: direction})
       when is_number(actual) and is_number(previous) do
    improved = if direction == :minimize, do: actual < previous, else: actual > previous
    {verdict(improved), nil, nil}
  end

  defp compare(actual, _, %{direction: _}) when is_number(actual),
    do: {:unknown, nil, :missing_baseline}

  defp compare(actual, _, %{equals: target})
       when (is_boolean(actual) and is_boolean(target)) or
              (is_binary(actual) and is_binary(target)) or
              (is_number(actual) and is_number(target)),
       do: {verdict(actual == target), nil, nil}

  defp compare(actual, _, rule)
       when is_number(actual) and (is_map_key(rule, :min) or is_map_key(rule, :max)) do
    gap = distance(actual, rule)
    {verdict(gap == 0), gap, nil}
  end

  defp compare(_, _, _), do: {:unknown, nil, :invalid_type}

  defp distance(value, %{min: min}) when value < min, do: min - value
  defp distance(value, %{max: max}) when value > max, do: value - max
  defp distance(_, _), do: 0

  # Remove float noise without turning a real gap into zero.
  defp round_gap(gap) when is_float(gap) and gap >= 1.0e-10, do: Float.round(gap, 12)
  defp round_gap(gap), do: gap

  defp verdict(true), do: :met
  defp verdict(false), do: :drift
end
