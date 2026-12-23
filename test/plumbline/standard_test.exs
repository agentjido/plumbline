defmodule Plumbline.StandardTest do
  use ExUnit.Case, async: true
  alias Plumbline.{Check, Standard}

  test "extend a reusable standard without changing the original or duplicating its prefix" do
    api = Standard.new!("api", [Check.new!("ready", "up", equals: true)])
    base = Standard.new!("service", [api])
    latency = Check.new!("fast", "ms", max: 100, requires: ["api.ready"])
    extended = Standard.extend!(base, [latency])
    release = Standard.new!("release", [extended])

    assert [%{id: "service.api.ready"}] = base.checks
    assert [%{id: "service.api.ready"}, %{id: "service.fast"}] = extended.checks
    assert [ready, fast] = Plumbline.assess(release, %{"up" => false, "ms" => 125}).results
    assert ready.id == "release.service.api.ready"
    assert fast.id == "release.service.fast"
    assert fast.blocked_by == [ready.id]
  end

  test "reject duplicate paths and invalid prerequisites across extensions" do
    check = Check.new!("ready", "up", equals: true)
    base = Standard.new!("service", [check])
    assert_raise ArgumentError, ~r/duplicate/, fn -> Standard.extend!(base, [check]) end

    assert_raise ArgumentError, ~r/unknown prerequisite/, fn ->
      Standard.extend!(base, [Check.new!("fast", "ms", max: 100, requires: ["missing"])])
    end
  end

  test "a prerequisite must already exist, including in nested standards" do
    build = Standard.new!("build", [Check.new!(:required, "compile", equals: 0)])
    dependent = Check.new!(:required, "dialyzer", equals: 0, requires: ["build.compile"])

    error = assert_raise ArgumentError, fn -> Standard.new!("p", [dependent, build]) end
    assert error.message =~ "p.dialyzer requires p.build.compile"
    assert error.message =~ "Move p.build.compile before p.dialyzer"

    assert_raise ArgumentError, ~r/Add p.build.compile before p.dialyzer/, fn ->
      Standard.new!("p", [dependent])
    end

    assert_raise ArgumentError, ~r/p.dialyzer cannot require itself/, fn ->
      Standard.new!("p", [%{dependent | requires: ["dialyzer"]}])
    end
  end
end
