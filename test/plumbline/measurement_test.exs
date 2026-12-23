defmodule Plumbline.MeasurementTest do
  use ExUnit.Case, async: true

  alias Plumbline.Measurement

  defmodule Unsafe do
    defstruct [:actual]
    def fetch(_, _), do: raise("unexpected Access callback")
  end

  @tag scenario: "bounds"
  test "bounds include the endpoints and compare before rounding" do
    for {value, rule, status, gap} <- [
          {90, %{min: 90}, :met, 0},
          {89.99, %{min: 90}, :drift, 0.01},
          {5, %{min: 5, max: 10}, :met, 0},
          {10, %{min: 5, max: 10}, :met, 0},
          {4, %{min: 5, max: 10}, :drift, 1},
          {13, %{min: 5, max: 10}, :drift, 3},
          {13.0, %{max: 10}, :drift, 3.0},
          {96.53, %{max: 90}, :drift, 6.53},
          {1.0e-13, %{max: 0}, :drift, 1.0e-13}
        ] do
      assert %{status: ^status, gap: ^gap, reason: nil} = Measurement.evaluate(value, rule)
    end
  end

  @tag scenario: "precision"
  test "mixed numbers retain the gap even beyond consecutive float integers" do
    limit = 9_007_199_254_740_992.0
    above = trunc(limit) + 1
    assert %{status: :drift, gap: 1} = Measurement.evaluate(above, %{max: limit})
    assert %{status: :drift, gap: 1} = Measurement.evaluate(limit, %{min: above})
    assert %{status: :drift, gap: 1} = Measurement.evaluate(-above, %{min: -limit})
    assert %{status: :drift} = Measurement.evaluate(above, %{equals: limit})
  end

  @tag scenario: "trend"
  test "the trend compares raw distances to the interval" do
    bounds = %{min: 5, max: 10}

    for {previous, actual, trend} <- [
          {4, 5, :improving},
          {5, 10, :stable},
          {4, 11, :stable},
          {4, 12, :worsening},
          {11.0, 11.0000000000001, :worsening}
        ] do
      sample = %{actual: actual, previous: previous, confidence: 0.7}
      assert %{trend: ^trend} = result = Measurement.evaluate(sample, bounds)
      assert Map.take(result, Map.keys(sample)) == sample
    end
  end

  @tag scenario: "precision"
  test "an unrepresentable fractional gap cannot hide a breach" do
    sample = %{actual: Integer.pow(10, 310), previous: 5}

    assert %{status: :drift, gap: nil, trend: :unknown} =
             Measurement.evaluate(sample, %{max: 0.5})
  end

  @tag scenario: "equality"
  test "equality checks retain false and zero and reject mismatched types" do
    assert %{status: :met} = Measurement.evaluate(false, %{equals: false})
    assert %{status: :met} = Measurement.evaluate(0, %{equals: 0.0})
    assert %{status: :drift} = Measurement.evaluate("fail", %{equals: "pass"})

    assert %{trend: :unknown} =
             Measurement.evaluate(%{actual: 2, previous: 1}, %{equals: 2})

    for value <- ["false", 0] do
      assert %{status: :unknown, reason: :invalid_type} =
               Measurement.evaluate(value, %{equals: false})
    end
  end

  @tag scenario: "evidence"
  test "missing evidence and invalid samples cannot satisfy a bound or invoke Access" do
    for value <- [nil, %{}, %{actual: nil}] do
      assert %{status: :unknown, reason: :missing_evidence} =
               Measurement.evaluate(value, %{max: 5})
    end

    for value <- [false, "5", ~D[2026-01-01], %Unsafe{actual: 0}] do
      assert %{status: :unknown, reason: :invalid_type, gap: nil} =
               Measurement.evaluate(value, %{max: 5})
    end
  end

  @tag scenario: "evidence"
  test "confidence is optional and must be in the closed unit interval" do
    for c <- [nil, 0, 1] do
      assert %{status: :met} = Measurement.evaluate(%{actual: 0, confidence: c}, %{max: 0})
    end

    for c <- [-1, 1.01, "1", false] do
      assert %{status: :unknown, reason: :invalid_confidence} =
               Measurement.evaluate(%{actual: 0, confidence: c}, %{max: 0})
    end
  end

  @tag scenario: "trend"
  test "a direction requires strict improvement over a known baseline" do
    rule = %{direction: :maximize}
    assert %{status: :unknown, reason: :missing_baseline} = Measurement.evaluate(5, rule)

    assert %{status: :drift, trend: :stable} =
             Measurement.evaluate(%{actual: 5, previous: 5}, rule)

    sample = %{actual: 6, previous: 5}
    assert %{status: :met, trend: :improving} = Measurement.evaluate(sample, rule)

    assert %{status: :drift, trend: :worsening} =
             Measurement.evaluate(sample, %{direction: :minimize})
  end

  @tag scenario: "rules"
  test "invalid rules fail before comparison" do
    for rule <- [
          %{},
          %{min: 5, max: 1},
          %{equals: true, min: 0},
          %{direction: :up},
          %{direction: :minimize, min: 1},
          %{min: "5"},
          %{bogus: 2}
        ] do
      assert_raise ArgumentError, fn -> Measurement.evaluate(nil, rule) end
    end
  end
end
