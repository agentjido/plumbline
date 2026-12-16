defmodule Plumbline.CredoEvidenceTest do
  use ExUnit.Case, async: true

  alias Plumbline.Contract.{Context, Observation}
  alias Plumbline.Plugins.{Credo, PlumblineCredo}

  @issue %{
    "check" => "Credo.Check.Warning.IoInspect",
    "filename" => "lib/demo.ex",
    "line_no" => 7,
    "message" => "Remove IO.inspect.",
    "scope" => "Demo.call",
    "trigger" => "IO.inspect"
  }

  test "the JSON pass uses the resolved configuration and environment of each command" do
    context = Context.current()
    {:ok, strict} = Credo.plan(context, [])
    {:ok, defaults} = Credo.plan(context, strict: false)
    {:ok, extra} = PlumblineCredo.plan(context, [])

    for spec <- [strict, defaults, extra] do
      result =
        Credo.measure(spec, fn "mix", args, opts ->
          assert args ==
                   (spec.args -- ~w(--format oneline)) ++ ~w(--format json --mute-exit-status)

          assert opts[:env] == spec.env ++ [{"MIX_ENV", "test"}]
          assert opts[:stderr_to_stdout]
          {JSON.encode!(%{issues: []}), 0}
        end)

      assert result == %Observation{metrics: %{findings: 0}}
    end
  end

  test "findings are ordered and distinct, with IDs independent of line numbers and root" do
    other = %{@issue | "line_no" => 15}
    report = measure([other, @issue])
    assert report == measure([@issue, other])
    assert report.metrics == %{findings: 2}
    assert [%{line: 7} = first, %{line: 15} = second] = report.findings
    assert first.file == "lib/demo.ex"
    assert first.symbol == "Demo.call"
    assert first.rule == @issue["check"]
    assert first.message == @issue["message"]
    refute first.id == second.id

    moved = %{@issue | "line_no" => 10, "filename" => Path.expand("lib/demo.ex")}
    assert measure([moved, other]).findings == [%{first | line: 10}, second]
    refute hd(measure([%{@issue | "trigger" => "IO.puts"}]).findings).id == first.id
  end

  test "file findings do not require a line, trigger or scope" do
    issue = %{@issue | "line_no" => nil, "trigger" => nil, "scope" => nil}
    assert [%{symbol: "lib/demo.ex"} = finding] = measure([issue]).findings
    refute Map.has_key?(finding, :line)
  end

  test "a failed or incomplete run supplies no count and does not expose command output" do
    {:ok, spec} = Credo.plan(Context.current(), [])

    for output <- [
          {~s({"issues":[]}), 1},
          {"skipped private file\n" <> ~s({"issues":[]}), 0},
          {"{}", 0},
          {JSON.encode!(%{issues: [@issue, %{}]}), 0},
          {JSON.encode!(%{issues: [%{@issue | "message" => nil}]}), 0}
        ] do
      result = Credo.measure(spec, fn _, _, _ -> output end)
      assert result.status == :error
      assert result.metrics == %{}
      assert result.findings == ["Credo did not return a complete JSON report."]
    end

    assert Credo.measure(spec, fn _, _, _ -> :erlang.error(:enoent) end).status == :error
  end

  defp measure(issues) do
    {:ok, spec} = Credo.plan(Context.current(), [])
    Credo.measure(spec, fn _, _, _ -> {JSON.encode!(%{issues: issues}), 0} end)
  end
end
