defmodule Laws.CompositionTest do
  use ExUnit.Case, async: true, group: :lynx_a
  use Lynx.Case
  setup {TestHelper, :silence_io}
  alias Plumbline.{Check, Standard}

  defp compose(repairable) do
    a = %Check{id: "a", fact: "shared", rule: %{min: 0}, repairable: repairable}
    b = %Check{id: "b", fact: "shared", rule: %{max: 1}, requires: ["a"]}
    inner = %Standard{id: "inner", checks: []} |> Standard.extend!([a, b])
    outer = %Standard{id: "outer", checks: []} |> Standard.extend!([inner])

    outer.checks == [
      %{a | id: "outer.inner.a"},
      %{b | id: "outer.inner.b", requires: ["outer.inner.a"]}
    ]
  end

  laws "composition", options: [maxRecDepth: 4096, maxHeartbeats: 1_000_000] do
    cutoff(ArgumentError)
    cutoff(String.Chars)
    cutoff(Enumerable)
    cutoff(Kernel.Utils)
    cutoff(Kernel)
    cutoff(Exception)
    cutoff(RuntimeError)

    law(nested(repairable),
      requires: repairable in [true, false],
      ensures: compose(repairable),
      proof: ~LEAN"""
      have cases : repairable = .atom "true" ∨ repairable = .atom "false" := by
        simpa [«nested:requires/1», Lynx.Term.true, Classical.or_iff_not_imp_left] using requires
      refine ⟨5, ?_⟩
      intro d h
      obtain ⟨d, rfl⟩ := Nat.exists_eq_add_of_le' h
      rcases cases with rfl | rfl <;> rfl
      """
    )
  end

  test "nesting preserves every check and prefixes its path at each level" do
    checks = for n <- 1..10, do: Check.new!("check#{n}", "shared", min: n)

    Enum.reduce(1..5, Standard.new!("base", checks), fn depth, inner ->
      id = "group#{depth}"
      outer = Standard.new!(id, [inner])
      assert outer.checks == Enum.map(inner.checks, &%{&1 | id: id <> "." <> &1.id})
      outer
    end)
  end
end
