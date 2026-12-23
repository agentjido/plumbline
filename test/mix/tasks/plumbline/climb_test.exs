defmodule Mix.Tasks.Plumbline.ClimbTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Climb
  alias Plumbline.Plan
  alias Plumbline.Plugins
  alias Plumbline.Runner

  @moduletag :tmp_dir
  @lock "test/plumbline/standard.lock"

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!(".formatter.exs")
    File.touch!("mix.lock")
    File.mkdir_p!("test/plumbline")
    :ok
  end

  test "five suggestions by default, in ladder order, with smaller and larger limits" do
    record(~w(dialyzer doctor coverage credo xref deps.unlock format compile))
    saved = File.read!("cover/plumbline-run.json")
    all = climb(["--limit", "20"])
    assert length(all) == 8

    assert Enum.map(all, &hd(String.split(&1, " · "))) ==
             ~w(Build Build Build Build Readable Tested Documented) ++ ["Type checked"]

    assert hd(all) =~ "compile --warnings-as-errors"
    assert hd(all) == Plumbline.Runner.report().next
    assert climb([]) == Enum.take(all, 5)

    assert Plumbline.Report.preview(Plumbline.Runner.report()) <> "\n" ==
             capture_io(fn -> Climb.run([]) end)

    assert climb(["--limit", "1"]) == [hd(all)]
    assert climb(["--limit", "7"]) == Enum.take(all, 7)
    assert File.read!("cover/plumbline-run.json") == saved
    refute File.exists?(@lock)
  end

  test "a failed API and distinct standalone checks precede ladder work" do
    File.mkdir_p!("test/plumbline")
    File.write!("test/plumbline/sample_test.exs", "use Plumbline.APICase")

    File.write!(
      ".plumbline.exs",
      "[plugins: [Plumbline.EvidenceHelper.Lint, Plumbline.EvidenceHelper.Custom]]"
    )

    record(
      ~w(credo Plumbline.EvidenceHelper.Lint Plumbline.EvidenceHelper.Lint api Plumbline.EvidenceHelper.Custom)
    )

    [api, lint, custom, credo] = climb([])
    assert api =~ "Review the API diff"
    assert lint =~ "Fix Plumbline.EvidenceHelper.Lint"
    assert custom =~ "Fix Plumbline.EvidenceHelper.Custom"
    assert credo =~ "Readable"
  end

  test "standalone tool guidance comes before standard and practice repairs" do
    File.write!(".plumbline.exs", "[ex_dna: true, covenant: true, reach: true, examples: true]")
    record(~w(examples format ex_dna obligations reach.check ex_dna))

    assert climb([]) == [
             "Inspect duplicate blocks with mix ex_dna --max-clones 0.",
             "Inspect forbidden dependencies with mix reach.check --arch.",
             "Build · Run mix format and review the diff.",
             "Inspect examples with mix plumbline --only examples --agent.",
             "Inspect obligations with mix plumbline --only obligations --agent."
           ]

    assert climb(["--limit", "2"]) == Enum.take(climb([]), 2)
  end

  test "a failing independent requirement is visible before the next advisory level" do
    File.write!(@lock, "plumbline 1\nthrough readable\n")
    File.write!(".plumbline.exs", "[covenant: true]")
    Plumbline.EvidenceHelper.record(["coverage", "obligations"], 87.29, [])

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "CI         FAIL · obligations"
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Measured   Readable"
    assert [first] = climb(["--limit", "1"])
    assert first == "Inspect obligations with mix plumbline --only obligations --agent."
    assert Plumbline.Runner.report().next == first

    Plumbline.EvidenceHelper.record(["coverage"], 87.29, [])
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "CI         PASS"
    assert [next] = climb([])
    assert next =~ "Raise coverage"
    File.write!("mix.lock", "changed")
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "CI         unverified"
  end

  test "both rule sets give file, line, rule and count from one saved run" do
    issue = fn file, line, priority ->
      %{
        filename: "lib/#{file}.ex",
        check: "Credo.Check.Rule#{priority}",
        line_no: line,
        priority: priority,
        message: "Use a shorter name."
      }
    end

    many = for i <- 1..6, do: issue.("file#{i}", i, 1)
    issues = [%{issue.("file6", 17, 3) | check: "Credo.Check.Rule1"} | many]
    extra = [%{issue.("extra", 1501, 8) | check: "Plumbline.Credo.MaxFileLength"}]

    capture_io(fn ->
      Runner.run(Plan.current(), fn
        "mix", ["credo", "--strict", "--format", "json"], _ ->
          {JSON.encode!(%{issues: issues}), 4}

        "mix", ["credo", "--strict", "--config-file", _, "--format", "json"], _ ->
          {JSON.encode!(%{issues: extra}), 8}

        "mix", ["plumbline.coverage" | _], _ ->
          {"| 94.00% | Total |", 0}

        _, _, _ ->
          {"", 0}
      end)
    end)

    evidence = File.read!("cover/plumbline-run.json")
    assert length(climb([])) == 5
    assert [first, second] = climb(["--limit", "2"])
    assert first =~ "lib/file6.ex:17 · Rule1 · 2 findings"
    assert second =~ "lib/file1.ex:1 · Rule1 · 1 finding"

    assert Plumbline.Report.preview(Plumbline.Runner.report(), 7) =~
             "lib/extra.ex:1501 · MaxFileLength"

    assert Plumbline.Runner.report().observations["credo"].metrics["findings"] == 7
    assert Plumbline.Runner.report().next == first
    assert File.read!("cover/plumbline-run.json") == evidence
  end

  test "available protection does not consume a repair slot" do
    File.write!(@lock, "plumbline 1\nthrough build\n")
    record(~w(doctor dialyzer), ["Fix module A.", "Fix module A.", "Fix module B."])
    [a, b, types] = climb(["--limit", "100"])

    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~
             "Available  Tested · 95% coverage · mix plumbline.lock"

    assert a == "Documented · Fix module A."
    assert b == "Documented · Fix module B."
    assert types =~ "Type checked"
    assert climb(["--limit", "2"]) == [a, b]
    File.touch!(".doctor.exs")
    assert climb([]) == ["Run mix plumbline.ci to measure this revision."]
    record(~w(doctor), ["Fix module A."])
    assert ["Documented · Use the standard Doctor policy to verify documentation."] = climb([])
  end

  test "the preview offers five repairs even when a stronger standard is available" do
    lock = "plumbline 1\nthrough build\n"
    File.write!(@lock, lock)
    record(["doctor"], Enum.map(1..6, &"Fix module #{&1}."))
    assert length(climb([])) == 5
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Available  Tested"
    assert Plumbline.Report.preview(Plumbline.Runner.report(), 2) =~ "Next repairs (2 of 6)"
    assert File.read!(@lock) == lock
  end

  test "fresh evidence includes Doctor findings and keeps the report concise" do
    config = %Doctor.Config{min_module_doc_coverage: 100, min_module_spec_coverage: 100}
    large = %{row("Large", 3) | has_struct_type_spec: false, has_module_doc: false}
    rows = [row("Small", 1), large, row("Good", 0)]

    capture_io(fn ->
      Runner.run(Plan.current(), fn
        "mix", ["doctor" | _], opts ->
          id = Map.new(opts[:env])["PLUMBLINE_DOCTOR_RUN"]
          previous = System.get_env("PLUMBLINE_DOCTOR_RUN")
          System.put_env("PLUMBLINE_DOCTOR_RUN", id)

          try do
            Plugins.Doctor.generate_report(rows, config)
          after
            if previous,
              do: System.put_env("PLUMBLINE_DOCTOR_RUN", previous),
              else: System.delete_env("PLUMBLINE_DOCTOR_RUN")
          end

          {"", 1}

        "mix", _, _ ->
          {"| 95.00% | Total |", 0}
      end)
    end)

    assert [large, small] = climb([])
    assert large =~ "Large (lib/Large.ex) · Add 3 @doc entries, 1 @moduledoc entry, a struct type"
    assert small =~ "Small (lib/Small.ex) · Add 1 @doc"
    assert Plumbline.Runner.report().next == large
    assert Path.wildcard("cover/.plumbline-*.json") == []
    record([])
    assert [] == climb([])
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "No repairs needed."
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "mix plumbline.lock"
  end

  test "a Doctor failure without module details gives a single repair" do
    record(["doctor"])
    assert Plumbline.Runner.report().observations["doctor"].findings == []
    assert [only] = climb([])
    assert only =~ "listed by doctor"
  end

  test "the agent preview preserves the human order and never refreshes evidence" do
    assert %{"state" => "unmeasured", "repairs" => [%{"action" => "measure"}]} = agent([])
    record(~w(compile format credo))
    before = File.read!("cover/plumbline-run.json")
    assert %{"total" => 3, "repairs" => [first, second]} = agent(~w(--limit 2))
    assert first["action"] == "inspect"
    assert [first["message"], second["message"]] == climb(~w(--limit 2))
    assert File.read!("cover/plumbline-run.json") == before
    refute File.exists?(@lock)
  end

  defp agent(args), do: capture_io(fn -> Climb.run(args ++ ["--agent"]) end) |> JSON.decode!()

  test "a missing, invalid, duplicate or unknown option fails before reading the project" do
    File.write!(".plumbline.exs", "raise :should_not_load")

    for args <- [
          ["--limit"],
          ["--limit", "0"],
          ["--limit", "-2"],
          ["--limit", "2.5"],
          ["--limit", "two"],
          ["--limit", "2x"],
          ["--limit", "2", "--limit", "3"],
          ["--agent", "--agent"],
          ["--limit", "2", "--propose"],
          ["--propose", "--limit", "2"],
          ["--other", "1"],
          ["4"]
        ] do
      assert_raise Mix.Error, ~r/--limit N.*positive integer.*default 5/, fn ->
        Climb.run(args)
      end
    end
  end

  defp climb(args) do
    output = capture_io(fn -> Climb.run(args) end)
    for [_, repair] <- Regex.scan(~r/^  \d+\. (.+)$/m, output), do: repair
  end

  defp record(failures, details \\ []) do
    Plumbline.EvidenceHelper.record(failures, 95.0, details)
  end

  defp row(name, docs) do
    %Doctor.ModuleReport{
      module: name,
      file: "lib/#{name}.ex",
      functions: 3,
      doc_coverage: Decimal.new(if(docs == 0, do: 100, else: 0)),
      spec_coverage: Decimal.new(100),
      missed_docs: docs,
      missed_specs: 0,
      has_module_doc: true,
      is_protocol_implementation: false,
      has_struct_type_spec: :not_struct,
      properties: []
    }
  end
end
