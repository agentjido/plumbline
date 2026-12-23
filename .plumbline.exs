[
  :jido,
  dependencies: [forbid: [:covenant]],
  test_suite: [
    measurement: [
      file: "test/plumbline/measurement_test.exs",
      scenarios: %{
        "bounds" => 1,
        "precision" => 2,
        "trend" => 2,
        "equality" => 1,
        "evidence" => 2,
        "rules" => 1
      }
    ]
  ]
]
