defmodule Laws.MeasurementTest do
  use ExUnit.Case, async: true, group: :lynx_b
  use Lynx.Case
  setup {TestHelper, :silence_io}
  alias Plumbline.Measurement

  defp status(value, rule), do: Measurement.evaluate(value, rule).status

  defp change(a, b, direction) do
    result = Measurement.evaluate(%{previous: a, actual: b}, %{direction: direction})
    {result.status, result.trend}
  end

  laws "measurements", options: [maxHeartbeats: 2_000_000] do
    cutoff(ArgumentError)
    cutoff(Float)

    law(unavailable(n),
      requires: is_integer(n),
      ensures:
        status(nil, %{min: n}) == :unknown and
          status(%{actual: n, confidence: -1}, %{max: n}) == :unknown and
          status(%{actual: n, confidence: 2}, %{equals: n}) == :unknown and
          status(%{actual: n, confidence: :bad}, %{direction: :maximize}) == :unknown,
      proof: ~LEAN"""
      cases n <;> simp [«unavailable:requires/1»] at requires
      rfl
      """
    )

    law(symmetry(a, b),
      requires: is_integer(a) and is_integer(b),
      ensures: change(a, b, :minimize) == change(b, a, :maximize),
      proof: ~LEAN"""
      cases a <;> simp [«symmetry:requires/2»] at requires
      rename_i x
      cases b <;> simp at requires
      rename_i y
      have order : (x < y ∧ ¬ y < x ∧ y ≠ x) ∨ y = x ∨ (y < x ∧ ¬ x < y) := by omega
      rcases order with ⟨h, h', ne⟩ | rfl | ⟨h, h'⟩
      all_goals
        iterate 8
          all_goals cbv
          all_goals try simp_all [Rat.lt_iff, Rat.eq_iff_mul_eq_mul, Lynx.Term.true, Lynx.Term.false]
      """
    )

    law(interval(a, b),
      requires: is_integer(a) and is_integer(b) and a <= b,
      ensures:
        status(a, %{min: a, max: b}) == :met and
          status(b, %{min: a, max: b}) == :met,
      proof: ~LEAN"""
      cases a <;> simp [«interval:requires/2»] at requires
      rename_i x
      cases b <;> simp at requires
      rename_i y
      have le : x ≤ y := by by_cases h : x ≤ y <;> simp [h] at requires <;> omega
      have order : (x < y ∧ ¬ y < x ∧ y ≠ x) ∨ y = x := by omega
      rcases order with ⟨lt, rev, ne⟩ | rfl
      all_goals
        iterate 10
          all_goals cbv
          all_goals try simp_all [Rat.lt_iff, Rat.eq_iff_mul_eq_mul, Lynx.Term.true, Lynx.Term.false]
      """
    )

    # For every pair x < y, x fails any floor at y and y fails any ceiling at x.
    # Moving either bound farther away therefore preserves drift.
    law(tightening(a, b),
      requires: is_integer(a) and is_integer(b) and a < b,
      ensures:
        status(a, %{min: b}) == :drift and status(b, %{max: a}) == :drift and
          Measurement.evaluate(a, %{min: b}).gap == b - a and
          Measurement.evaluate(b, %{max: a}).gap == b - a,
      proof: ~LEAN"""
      cases a <;> simp [«tightening:requires/2»] at requires
      rename_i x
      cases b <;> simp at requires
      rename_i y
      have lt : x < y := by by_cases h : x < y <;> simp [h] at requires <;> omega
      have ne : y ≠ x := by omega
      have rev : ¬ y < x := by omega
      iterate 10
        all_goals cbv
        all_goals try simp [rev, ne, lt, Rat.lt_iff, Rat.eq_iff_mul_eq_mul, Lynx.Term.true]
      """
    )
  end
end
