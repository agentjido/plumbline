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
# Mix prints build output to stdout before the task starts whenever it
# compiles a dependency, so the report is the last line of stdout (#47).
# Remove the app file so this run compiles Plumbline first on every Elixir.
rm _build/dev/lib/plumbline/ebin/plumbline.app
mix plumbline --agent >full.out || { cat full.out; exit 1; }
grep -qx 'Generated plumbline app' full.out
tail -n 1 full.out >full.json
mix plumbline --only coverage --agent >focused.out || { cat focused.out; exit 1; }
tail -n 1 focused.out >focused.json
mix plumbline.climb --compact --limit 1
echo '[:jido]' > .plumbline.exs
mix plumbline.climb --with-llm --only llm --compact | tail -n 1 |
  jq -e '.passed and .breakdown.reviews.unknown == 11'
mix plumbline.llm --list | grep jido_consumer
jq -es '
  map(.checks[] | select(.fact == "coverage").actual) |
  length == 2 and .[0] == .[1] and .[0] > 0
' full.json focused.json || {
  # Show the output when a report fails to parse or the coverage differs.
  for report in full.out focused.out; do
    echo "--- $report"
    head -c 600 "$report"
    echo
  done
  exit 1
}

# The sample has no optional Credo packages. Exercise both explicit opt-ins.
cat >.plumbline.exs <<'EOF2'
[jido: [test_hygiene: true]]
EOF2
cat >test/probe_test.exs <<'EOF2'
defmodule ProbeTest do
  use ExUnit.Case, async: false

  setup context do
    Plumbline.Plugins.TestEvidence.watch(context, :sample, :probe)
  end

  setup_all do
    shared = spawn(fn -> Process.sleep(:infinity) end)
    on_exit(fn -> Process.exit(shared, :kill) end)
    %{shared: shared}
  end

  test "shared worker and restored setting", %{shared: shared} do
    assert is_pid(shared)
    assert Sample.read(%Sample{value: 42}) == 42
    Application.put_env(:sample, :probe, :temporary)
    on_exit(fn -> Application.delete_env(:sample, :probe) end)
  end

  test "direct child survives the test" do
    spawn(fn -> Process.sleep(:infinity) end)
  end

  test "outcome changes with the seed" do
    if Plumbline.Plugins.TestEvidence in ExUnit.configuration()[:formatters] do
      refute ExUnit.configuration()[:seed] == 41
    end
  end
end
EOF2
# The sample deliberately violates each selected check. Require the CI exit
# status as well as the evidence, so a command error cannot count as drift.
expect_failure() {
  local status=0
  mix plumbline "$@" --agent > failure.out || status=$?
  if [[ $status != 1 ]]; then
    cat failure.out >&2
    return 1
  fi
  tail -n 1 failure.out
}
expect_failure --only plumbline_credo |
  jq -e '.passed == false and (.checks[0].evidence.rules["Plumbline.Credo.NoProcessSleepInTests"] == 2)'
cat >.plumbline.exs <<'EOF2'
[
  :test,
  Plumbline.Plugins.Mix.Test.coverage(1),
  test_evidence: [
    isolation: true,
    reliability: [seeds: [17, 41], files: ["test/probe_test.exs"]]
  ]
]
EOF2
expect_failure |
  jq -e '.passed == false and .breakdown.required.drift == 2 and
    (.checks | map(.fact)) == ["test", "coverage", "test_isolation", "test_reliability"] and
    .checks[2].evidence.watched == 3 and .checks[2].actual == 1 and
    .checks[2].evidence.findings[0].children == 1 and
    .checks[3].evidence.findings[0].outcomes == ["passed", "failed"]'
expect_failure --only test_isolation |
  jq -e '.passed == false and (.checks | map(.fact)) == ["test", "test_isolation"] and .checks[1].actual == 1'
expect_failure --only test_reliability |
  jq -e '.passed == false and (.checks | map(.fact)) == ["test_reliability"] and .checks[0].actual == 1'
