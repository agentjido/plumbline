[
  %Plumbline.Standard.Requirement{
    id: "plumbline.standard.I1",
    boundary: "Plumbline.Tune.Project.for_project/2",
    must: "Derive required cases from package declarations before any tests run.",
    cases: %{
      "disabled" => "A configuration override cannot remove local requirements.",
      "invalid" => "Missing or invalid declarations produce specification gaps.",
      "duplicate" => "Duplicate or incomplete declarations cannot establish conformance."
    }
  },
  %Plumbline.Standard.Requirement{
    id: "plumbline.proofs.I1",
    boundary: "Plumbline.Plugins.Practice.run/3",
    must: "Require a passing execution for each named case.",
    cases: %{
      "identity" => "A test rename or execution order change preserves case identity.",
      "inconclusive" => "Missing, ambiguous or inconclusive results block the check.",
      "absent_suite" => "Missing behavior tests cannot trigger a fallback to unrelated tests.",
      "covenant" => "A local case cannot supply evidence for a separate Covenant obligation."
    }
  },
  %Plumbline.Standard.Requirement{
    id: "plumbline.tune.I1",
    boundary: "Plumbline.Tune.run/1",
    must: "Identify lost behavior when comparing a candidate with a baseline.",
    cases: %{
      "equal_totals" => "Report a lost case even if another case starts to pass.",
      "fixture_change" => "A change to an approved fixture prevents completion."
    }
  }
]
