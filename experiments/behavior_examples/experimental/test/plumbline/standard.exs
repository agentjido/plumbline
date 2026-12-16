[
  %Plumbline.Standard.Requirement{
    id: "llmdb.experimental.I1",
    boundary: "LLMDB.Normalize.normalize_models/1",
    must: "Keep the :experimental key and convert only the keys inside it to strings.",
    cases: %{
      "nested_list" => "Keys in list entries become strings. Sibling metadata stays intact."
    }
  },
  %Plumbline.Standard.Requirement{
    id: "llmdb.flex.I1",
    boundary: "LLMDB.Enrich.Flex.enrich_models/2",
    must: "Apply the provider's versioned Flex policy to the selected model.",
    cases: %{
      "versioned_policy" => "Keep the region and add the model version under Flex constraints."
    }
  }
]
