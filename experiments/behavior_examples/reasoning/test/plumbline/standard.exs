[
  %Plumbline.Standard.Requirement{
    id: "llmdb.hosted_reasoning.I1",
    boundary: "LLMDB.Enrich.enrich_models/1",
    must:
      "Bedrock models with reasoning enabled inherit missing reasoning data from native Claude.",
    cases: %{
      "map" => "A map inherits thinking types, effort levels and thinking constraints.",
      "validated_model" => "A validated LLMDB.Model inherits the same data and stays a struct."
    }
  }
]
