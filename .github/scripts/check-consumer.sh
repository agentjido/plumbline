#!/usr/bin/env bash
set -euo pipefail

root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir lib test
cat >mix.exs <<EOF
defmodule Sample.MixProject do
  use Mix.Project

  def project do
    [
      app: :sample,
      version: "0.1.0",
      deps: [{:plumbline, path: "$root", only: [:dev, :test], runtime: false}]
    ]
  end
end
EOF
cat >lib/sample.ex <<'EOF'
defmodule Sample do
  @enforce_keys [:value]
  defstruct [:value]
  def read(%Sample{value: value}), do: value
end
EOF
echo 'ExUnit.start(exclude: [:integration])' > test/test_helper.exs
cat >test/sample_test.exs <<'EOF'
defmodule SampleTest do
  use Plumbline.APICase, async: true

  public_api Sample do
    @struct value: :required
    @function read: 1
  end

  @tag :integration
  test "read" do
    assert Sample.read(%Sample{value: 42}) == 42
  end
end
EOF
echo '[:test, Plumbline.Plugins.Mix.Test.coverage(1), test_suite: [integration: [tag: :integration, include: [:integration]]]]' > .plumbline.exs
mix deps.get
mix compile --warnings-as-errors
MIX_ENV=test mix compile --warnings-as-errors
mix plumbline --agent >full.json || { cat full.json; exit 1; }
mix plumbline --only coverage --agent >focused.json || { cat focused.json; exit 1; }
mix plumbline.climb --compact --limit 1
echo '[:jido]' > .plumbline.exs
mix plumbline.climb --with-llm --only llm --compact | jq -e '.passed and .breakdown.reviews.unknown == 11'
mix plumbline.llm --list | grep jido_consumer
jq -es '
  map(.checks[] | select(.fact == "coverage").actual) |
  length == 2 and .[0] == .[1] and .[0] > 0
' full.json focused.json || {
  # Show what precedes the JSON when a report fails to parse.
  for report in full.json focused.json; do
    echo "--- $report"
    head -c 600 "$report"
    echo
  done
  exit 1
}
