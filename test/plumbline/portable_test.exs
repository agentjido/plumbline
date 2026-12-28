defmodule Plumbline.PortableTest do
  use ExUnit.Case, async: true

  alias Plumbline.{Assessment, Check, Standard}

  # Keeper 8589e5a examples/v2 and examples/portable, after resolving local inputs.
  defp quality(minimum) do
    Standard.new!("quality", [
      Check.new!("coverage", "lines_pct", min: minimum, unit: "percent")
    ])
  end

  defp preview, do: Check.new!("preview", "preview_passed", equals: true, severity: :critical)

  defp library do
    Standard.new!("library", [
      quality(96),
      Standard.new!("release", [preview(), Check.new!("package_rules", "package_exit", equals: 0)])
    ])
  end

  defp library_facts(score),
    do: %{"lines_pct" => score, "preview_passed" => true, "package_exit" => 0}

  defp row(id, fact, actual, rule, fields \\ []) do
    Map.merge(
      %{
        id: id,
        fact: fact,
        actual: actual,
        rule: rule,
        severity: :warning,
        unit: nil,
        status: :met,
        action: :none,
        reason: nil,
        gap: nil,
        previous: nil,
        confidence: nil,
        trend: :unknown,
        evidence: %{}
      },
      Map.new(fields)
    )
  end

  defp release_rows do
    [
      row("library.release.preview", "preview_passed", true, %{equals: true},
        severity: :critical
      ),
      row("library.release.package_rules", "package_exit", 0, %{equals: 0})
    ]
  end

  defp verify(assessment, rows, ci_passes, climb) do
    assert assessment.results === rows
    assert assessment.errors == %{}
    assert Assessment.passed?(assessment) == ci_passes
    assert Assessment.met?(assessment) == (climb == [])
    assert Enum.map(Assessment.climb(assessment), & &1.id) == climb
  end

  test "the library and dashboard share a standard with different coverage minimums" do
    dashboard =
      Standard.new!("dashboard", [
        quality(92),
        Standard.new!("release", [preview()]),
        Standard.new!("web", [Check.new!("bundle", "bundle_kib", max: 250, unit: "KiB")])
      ])

    facts = %{"lines_pct" => 94.2, "preview_passed" => true, "bundle_kib" => 218}

    extra = [
      row("dashboard.release.preview", "preview_passed", true, %{equals: true},
        severity: :critical
      ),
      row("dashboard.web.bundle", "bundle_kib", 218, %{max: 250}, unit: "KiB", gap: 0)
    ]

    for {standard, input, minimum, other} <- [
          {library(), library_facts(96.53), 96, release_rows()},
          {dashboard, facts, 92, extra}
        ] do
      id = standard.id <> ".quality.coverage"
      score = input["lines_pct"]
      floor = row(id, "lines_pct", score, %{min: minimum}, unit: "percent", gap: 0)

      verify(Plumbline.assess(standard, input), [floor | other], true, [])
    end
  end

  test "the portable service suggests an editor repair while both metrics improve" do
    service =
      Standard.new!("service", [
        Check.new!("repository.editor", ".editorconfig",
          equals: true,
          severity: :critical,
          repairable: true
        ),
        Check.new!("repository.readme", "README.md", equals: true),
        Check.new!("quality.coverage", "coverage", min: 96, unit: "percent"),
        Check.new!("quality.latency", "latency_ms",
          direction: :minimize,
          unit: "ms"
        )
      ])

    facts = %{
      ".editorconfig" => false,
      "README.md" => true,
      "coverage" => %{actual: 94.2, previous: 91, confidence: 1.0},
      "latency_ms" => %{actual: 103, previous: 120}
    }

    # Keeper's :repair suggestion maps to :plan. A reading never grants a write.
    rows = [
      row("service.repository.editor", ".editorconfig", false, %{equals: true},
        status: :drift,
        severity: :critical,
        action: :plan
      ),
      row("service.repository.readme", "README.md", true, %{equals: true}),
      row("service.quality.coverage", "coverage", 94.2, %{min: 96},
        unit: "percent",
        status: :drift,
        action: :review,
        previous: 91,
        confidence: 1.0,
        gap: 1.8,
        trend: :improving
      ),
      row("service.quality.latency", "latency_ms", 103, %{direction: :minimize},
        unit: "ms",
        previous: 120,
        trend: :improving
      )
    ]

    verify(Plumbline.assess(service, facts), rows, false, [
      "service.repository.editor",
      "service.quality.coverage"
    ])
  end

  test "a dated exception affects CI only for known drift through its last UTC day" do
    id = "library.quality.coverage"

    for {score, expiry, expired, applied, gap} <- [
          {88, ~D[2026-12-22], false, true, 8},
          {nil, ~D[2026-12-22], false, false, nil},
          {88, ~D[2026-12-21], true, false, 8}
        ] do
      opts = [
        at: ~U[2026-12-22 23:59:59Z],
        exceptions: %{id => %{reason: "migration", expires: expiry}}
      ]

      exception = %{
        reason: "migration",
        expires: Date.to_iso8601(expiry),
        expired: expired,
        applied: applied
      }

      state =
        if is_nil(score),
          do: [status: :unknown, action: :blocked, reason: :missing_evidence],
          else: [status: :drift, action: :review]

      floor =
        row(
          id,
          "lines_pct",
          score,
          %{min: 96},
          state ++ [unit: "percent", gap: gap, exception: exception]
        )

      result = Plumbline.assess(library(), library_facts(score), opts)
      verify(result, [floor | release_rows()], applied, [floor.id])
    end
  end
end
