defmodule Laws.VerdictTest do
  use ExUnit.Case, async: true, group: :lynx_a
  use Lynx.Case
  setup {TestHelper, :silence_io}

  alias Plumbline.{Assessment, Check, Standard}

  # Both verdicts use Enum.all? on lists. Check each valid row shape in
  # isolation. Only required checks can have an exception. The constructor
  # converts UTC dates to a boolean before it annotates a row.
  defp verdict(status, review, exception) do
    row = Assessment.annotate(%{status: status, review: review}, exception)
    verdict(row)
  end

  defp verdict(row) do
    result = %Assessment{standard: "service", errors: %{}, results: [row]}
    {Assessment.met?(result), Assessment.passed?(result)}
  end

  defp passed?(rows),
    do: Assessment.passed?(%Assessment{standard: "s", results: rows, errors: %{}})

  laws "verdicts" do
    cutoff(Enumerable)

    law(failed_requirement(rows),
      requires: is_list(rows),
      ensures: not passed?([%{status: :drift} | rows]),
      proof: ~LEAN"""
      refine ⟨1, ?_⟩
      rintro (_ | depth) h
      · omega
      rfl
      """
    )

    law(informational_review(rows, status),
      requires: passed?([%{status: :met} | rows]),
      ensures: passed?([%{review: true, status: status} | rows]),
      proof: ~LEAN"""
      obtain ⟨n, hn⟩ := requires
      refine ⟨n + 1, ?_⟩
      rintro (_ | depth) h
      · omega
      exact hn (depth + 1) (by omega)
      """
    )

    law(swap(a, b, rows),
      requires: passed?([a, b | rows]),
      ensures: passed?([b, a | rows]),
      proof: ~LEAN"""
      obtain ⟨n, hn⟩ := requires
      refine ⟨n + 1, ?_⟩
      rintro (_ | depth) h
      · omega
      specialize hn (depth + 1) (by omega)
      let dispatch := Lynx.Dispatcher.ofTable Erlang.program.fun_table (depth + 1)
      let pred := Lynx.Term.function false "Elixir.Plumbline.Assessment" "-passed?/1-fun-0-" 1 #[]
      let run := fun xs => Elixir.Enum.«predicate_list/3» dispatch xs Lynx.Term.true pred
      change run (.cons a (.cons b rows)) = .ok Lynx.Term.true at hn
      change run (.cons b (.cons a rows)) = .ok Lynx.Term.true
      simp only [run, Elixir.Enum.«predicate_list/3»] at hn ⊢
      cases ha : dispatch.pure pred #[a] <;> simp [ha] at hn ⊢
      cases hb : dispatch.pure pred #[b] <;> simp [hb] at hn ⊢
      all_goals
        have yes : Erlang.erlang.«==/2» (.atom "true") (.atom "true") = .ok (.atom "true") := rfl
        have no : Erlang.erlang.«==/2» (.atom "false") (.atom "true") = .ok (.atom "false") := rfl
        have neg : Erlang.erlang.«not/1» (.atom "true") = .ok (.atom "false") := rfl
        repeat' (split at hn <;> simp_all)
      """
    )

    # Bypass annotate/2 to check rows with an inconsistent applied flag.
    law(applied_requires_active_drift(expired),
      requires: expired in [true, false],
      ensures:
        verdict(%{
          status: :unknown,
          exception: %{applied: true, expired: expired}
        }) ==
          {false, false} and
          verdict(%{
            status: :drift,
            exception: %{applied: true, expired: expired}
          }) ==
            {false, not expired},
      proof: ~LEAN"""
      have cases : expired = .atom "true" ∨ expired = .atom "false" := by
        simpa [«applied_requires_active_drift:requires/1», Lynx.Term.true, Classical.or_iff_not_imp_left] using requires
      refine ⟨1, ?_⟩
      rintro (_ | depth) h
      · omega
      rcases cases with rfl | rfl <;> rfl
      """
    )

    # Tuples give {met?, passed?}. An active exception can excuse only drift.
    law(dated_exception(expired),
      requires: expired in [true, false],
      ensures:
        verdict(:unknown, false, %{expired: expired}) == {false, false} and
          verdict(:drift, false, %{expired: expired}) == {false, not expired} and
          verdict(:met, false, %{expired: expired}) == {true, true} and
          not Assessment.annotate(%{status: :met, required: true}, %{expired: expired}).exception.applied,
      proof: ~LEAN"""
      have cases : expired = .atom "true" ∨ expired = .atom "false" := by
        simpa [«dated_exception:requires/1», Lynx.Term.true, Classical.or_iff_not_imp_left] using requires
      refine ⟨1, ?_⟩
      rintro (_ | depth) h
      · omega
      rcases cases with rfl | rfl <;> rfl
      """
    )

    law(without_exception(review),
      requires: review in [true, false],
      ensures:
        verdict(:unknown, review, nil) == {false, review} and
          verdict(:drift, review, nil) == {false, review} and
          verdict(:met, review, nil) == {true, true},
      proof: ~LEAN"""
      have cases : review = .atom "true" ∨ review = .atom "false" := by
        simpa [«without_exception:requires/1», Lynx.Term.true, Classical.or_iff_not_imp_left] using requires
      refine ⟨1, ?_⟩
      rintro (_ | depth) h
      · omega
      rcases cases with rfl | rfl <;> rfl
      """
    )
  end

  test "a required check with missing evidence blocks a pass alongside excused drift" do
    standard =
      Standard.new!("service", [
        Check.new!("ready", "up", equals: true),
        Check.new!("healthy", "health", equals: true)
      ])

    exception = %{reason: "maintenance", expires: ~D[2026-12-22]}

    opts = [
      at: ~U[2026-12-22 12:00:00Z],
      exceptions: %{"service.ready" => exception, "service.healthy" => exception}
    ]

    refute Assessment.passed?(Plumbline.assess(standard, %{"up" => false}, opts))

    assert Assessment.passed?(
             Plumbline.assess(standard, %{"up" => false, "health" => true}, opts)
           )

    result = Plumbline.assess(standard, %{"up" => true, "health" => true}, opts)
    assert Assessment.met?(result)
    assert Assessment.passed?(result)
  end

  test "the constructor applies a dated exception only to known drift through its last UTC day" do
    standard = Standard.new!("service", [Check.new!("ready", "up", equals: true)])
    exception = %{reason: "maintenance", expires: ~D[2026-12-22]}

    for {facts, status} <- [{%{}, :unknown}, {%{"up" => false}, :drift}, {%{"up" => true}, :met}],
        {at, active} <- [
          {~U[2026-12-21 00:00:00Z], true},
          {~U[2026-12-22 23:59:59Z], true},
          {~U[2026-12-23 00:00:00Z], false}
        ] do
      result =
        Plumbline.assess(standard, facts, at: at, exceptions: %{"service.ready" => exception})

      applied = status == :drift and active
      assert [%{status: ^status, exception: %{applied: ^applied}}] = result.results
      assert Assessment.passed?(result) == (status == :met or applied)
      assert Assessment.met?(result) == (status == :met)
    end
  end
end
