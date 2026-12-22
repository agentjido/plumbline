defmodule Plumbline.MeasurementTest do
  use ExUnit.Case, async: true

  alias Plumbline.Measurement

  test "bounds are inclusive and the gap is the distance to the interval" do
    for {value, rule, status, gap} <- [
          {90, %{min: 90}, :met, 0},
          {89.99, %{min: 90}, :drift, 0.01},
          {5, %{min: 5, max: 10}, :met, 0},
          {4, %{min: 5, max: 10}, :drift, 1},
          {13, %{min: 5, max: 10}, :drift, 3},
          {96.53, %{max: 90}, :drift, 6.53}
        ] do
      assert %{status: ^status, gap: ^gap, reason: nil} = Measurement.evaluate(value, rule)
    end

    assert %{status: :drift, gap: gap} = Measurement.evaluate(1.0e-13, %{max: 0})
    assert gap > 0
  end

  test "missing values and type mismatches are unknown" do
    assert %{status: :unknown, reason: :missing_evidence} =
             Measurement.evaluate(nil, %{equals: true})

    for {value, rule} <- [{"false", %{equals: false}}, {false, %{min: 1}}, {"5", %{max: 9}}] do
      assert %{status: :unknown, gap: nil, reason: :invalid_type} =
               Measurement.evaluate(value, rule)
    end

    assert %{status: :met} = Measurement.evaluate(false, %{equals: false})
    assert %{status: :drift} = Measurement.evaluate("fail", %{equals: "pass"})
  end

  test "a direction requires strict improvement over a known baseline" do
    rule = %{direction: :maximize}
    assert %{status: :unknown, reason: :missing_baseline} = Measurement.evaluate(5, rule)
    assert %{status: :drift} = Measurement.evaluate(%{actual: 5, previous: 5}, rule)
    assert %{status: :met} = Measurement.evaluate(%{actual: 6, previous: 5}, rule)

    assert %{status: :drift} =
             Measurement.evaluate(%{actual: 6, previous: 5}, %{direction: :minimize})
  end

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
      assert_raise ArgumentError, fn -> Measurement.evaluate(2, rule) end
    end
  end
end
