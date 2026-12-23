defmodule Laws.ClimbTest do
  use ExUnit.Case
  use Lynx.Case

  alias Plumbline.Assessment

  defp ranked(reverse) do
    met = %{id: "a", required: true, status: :met}
    unknown = %{id: "b", required: true, status: :unknown}
    drift = %{id: "c", required: false, status: :drift}
    rows = if reverse, do: [drift, met, unknown], else: [unknown, met, drift]
    result = %Assessment{standard: "s", results: rows, errors: %{}}
    gaps = Assessment.climb(result)

    gaps == [Map.put(unknown, :action, :investigate), drift] and
      Assessment.climb(result, limit: 1) == Enum.take(gaps, 1)
  end

  laws "climb", options: [maxRecDepth: 4096, maxHeartbeats: 1_000_000] do
    cutoff(ArgumentError)
    cutoff(String.Chars)
    cutoff(Enumerable)
    cutoff(Kernel.Utils)
    cutoff(Kernel)
    cutoff(Exception)
    cutoff(RuntimeError)
    cutoff(IO)
    cutoff(&Enum.take_every_list/3)

    law(gaps_and_prefix(reverse),
      requires: reverse in [true, false],
      ensures: ranked(reverse),
      proof: ~LEAN"""
      have cases : reverse = .atom "true" ∨ reverse = .atom "false" := by
        simpa [«gaps_and_prefix:requires/1», Lynx.Term.true, Classical.or_iff_not_imp_left] using requires
      refine ⟨5, ?_⟩
      intro d h
      obtain ⟨d, rfl⟩ := Nat.exists_eq_add_of_le' h
      rcases cases with rfl | rfl <;> rfl
      """
    )
  end

  test "each positive limit selects a prefix for mixed requirements and goals" do
    for size <- 1..12 do
      rows =
        for i <- 1..size do
          %{id: i, required: rem(i, 2) == 0, status: Enum.at([:met, :unknown, :drift], rem(i, 3))}
        end

      result = %Assessment{standard: "s", results: rows, errors: %{}}
      gaps = Assessment.climb(result)
      refute Enum.any?(gaps, &(&1.status == :met))

      for limit <- 1..(size + 1),
          do: assert(Assessment.climb(result, limit: limit) == Enum.take(gaps, limit))
    end
  end
end
