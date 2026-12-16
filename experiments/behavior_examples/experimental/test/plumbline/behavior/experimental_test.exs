defmodule ExperimentalKeysTest do
  use ExUnit.Case, async: true
  @moduletag obligation: "llmdb.experimental.I1"

  @tag scenario: "nested_list"
  test "normalization converts keys only inside :experimental" do
    extra = %{experimental: %{tiers: [%{quota: %{daily: 12}}]}, billing: %{currency: "USD"}}
    [model] = LLMDB.Normalize.normalize_models([%{id: "swift", provider: :azure, extra: extra}])

    assert model.extra == %{
             experimental: %{"tiers" => [%{"quota" => %{"daily" => 12}}]},
             billing: %{currency: "USD"}
           }
  end
end

defmodule FlexPolicyTest do
  use ExUnit.Case, async: true
  @moduletag obligation: "llmdb.flex.I1"

  @tag scenario: "versioned_policy"
  test "Flex reads string keys under :experimental without a normalization pass" do
    policy = %{
      "supported" => true,
      "models" => %{"swift" => "2026-09"},
      "constraints" => %{"region" => "west"}
    }

    provider = %{id: :azure, extra: %{experimental: %{"modes" => %{"flex" => policy}}}}
    model = %{id: "swift", provider: :azure, extra: %{}}
    [result] = LLMDB.Enrich.Flex.enrich_models([provider], [model])

    assert get_in(result.extra, [:experimental, "modes", "flex"]) == %{
             "supported" => true,
             "constraints" => %{"region" => "west", "model_version" => "2026-09"}
           }
  end
end
