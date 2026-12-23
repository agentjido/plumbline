defmodule Plumbline.Measurement do
  @moduledoc "Compare a scalar observation with an equality, interval or improvement rule."

  @type rule :: %{
          optional(:min) => number(),
          optional(:max) => number(),
          optional(:equals) => boolean() | number() | String.t(),
          optional(:direction) => :minimize | :maximize
        }
  @type result :: %{
          status: :met | :drift | :unknown,
          reason: atom() | nil,
          gap: number() | nil,
          actual: term(),
          previous: term(),
          confidence: term(),
          trend: :improving | :stable | :worsening | :unknown
        }

  @doc "Reject mixed, empty or invalid rules before collecting evidence."
  @spec validate!(term()) :: :ok
  def validate!(%{direction: d} = rule)
      when map_size(rule) == 1 and d in [:minimize, :maximize],
      do: :ok

  def validate!(%{equals: v} = rule)
      when map_size(rule) == 1 and (is_boolean(v) or is_number(v) or is_binary(v)),
      do: :ok

  def validate!(%{min: min, max: max} = rule)
      when map_size(rule) == 2 and is_number(min) and is_number(max) and min <= max,
      do: :ok

  def validate!(%{min: min} = rule) when map_size(rule) == 1 and is_number(min), do: :ok
  def validate!(%{max: max} = rule) when map_size(rule) == 1 and is_number(max), do: :ok
  def validate!(_), do: raise(ArgumentError, "invalid measurement rule")

  @doc """
  Evaluate a scalar or a sample with actual, previous and confidence fields.
  An interval breach stays drift even if the gap exceeds the numeric range.
  """
  @spec evaluate(term(), rule()) :: result()
  def evaluate(sample, rule) do
    validate!(rule)
    fields = if is_non_struct_map(sample), do: sample, else: %{actual: sample}
    actual = Map.get(fields, :actual)
    previous = Map.get(fields, :previous)
    confidence = Map.get(fields, :confidence)
    {status, gap, reason} = compare(actual, previous, confidence, rule)

    %{
      status: status,
      gap: display_gap(gap),
      reason: reason,
      actual: actual,
      previous: previous,
      confidence: confidence,
      trend: trend(previous, actual, rule)
    }
  end

  defp compare(_, _, c, _) when not is_nil(c) and not (is_number(c) and c >= 0 and c <= 1),
    do: {:unknown, nil, :invalid_confidence}

  defp compare(nil, _, _, _), do: {:unknown, nil, :missing_evidence}

  defp compare(actual, previous, _, %{direction: _} = rule)
       when is_number(actual) and is_number(previous),
       do: verdict(trend(previous, actual, rule) == :improving)

  defp compare(actual, _, _, %{direction: _}) when is_number(actual),
    do: {:unknown, nil, :missing_baseline}

  defp compare(actual, _, _, %{equals: target})
       when (is_boolean(actual) and is_boolean(target)) or
              (is_binary(actual) and is_binary(target)) or
              (is_number(actual) and is_number(target)),
       do: verdict(actual == target)

  defp compare(actual, _, _, rule)
       when is_number(actual) and (is_map_key(rule, :min) or is_map_key(rule, :max)),
       do: interval(actual, rule)

  defp compare(_, _, _, _), do: {:unknown, nil, :invalid_type}

  defp verdict(true), do: {:met, nil, nil}
  defp verdict(false), do: {:drift, nil, nil}

  defp interval(n, %{min: min}) when n < min, do: {:drift, difference(min, n), nil}
  defp interval(n, %{max: max}) when n > max, do: {:drift, difference(n, max), nil}
  defp interval(_, _), do: {:met, 0, nil}

  defp difference(a, b) when is_integer(a) and is_integer(b), do: a - b

  # Converting large integers to floats can erase a one-unit gap.
  @float_limit 9_007_199_254_740_992
  defp difference(a, b)
       when (a >= @float_limit or b <= -@float_limit) and a == trunc(a) and b == trunc(b),
       do: trunc(a) - trunc(b)

  defp difference(a, b) do
    a - b
  rescue
    ArithmeticError -> nil
  end

  defp display_gap(gap) when is_float(gap) and gap >= 1.0e-10, do: Float.round(gap, 12)
  defp display_gap(gap), do: gap

  defp trend(p, a, _) when not is_number(p) or not is_number(a), do: :unknown
  defp trend(_, _, %{equals: _}), do: :unknown
  defp trend(p, a, %{direction: :maximize}), do: change(p, a)
  defp trend(p, a, %{direction: :minimize}), do: change(a, p)
  defp trend(p, a, rule), do: change(elem(interval(a, rule), 1), elem(interval(p, rule), 1))

  defp change(a, b) when is_nil(a) or is_nil(b), do: :unknown
  defp change(a, b) when a < b, do: :improving
  defp change(a, b) when a > b, do: :worsening
  defp change(_, _), do: :stable
end
