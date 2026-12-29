defmodule Plumbline.Plugins.MutationTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline.{Climb, Mutate}
  alias Plumbline.{Assessment, Config, Project, Recommendation}
  alias Plumbline.Plugins.Mutation
  alias Plumbline.Plugins.Mutation.{Mutant, Target, Worker}

  @moduletag :tmp_dir
  @target "test/plumbline/mutations/sample.exs"

  defp fixture(dir, fun) do
    File.cd!(dir, fn ->
      File.mkdir_p!(Path.dirname(@target))

      File.write!(
        @target,
        ~S([source: "sample.ex", exunit: "test/case.exs", lynx: "test/laws.exs", sites: ["a < b"]])
      )

      File.write!(
        "sample.ex",
        "defmodule PlumblineMutationSample do\n def lt(a,b), do: a < b\nend"
      )

      for file <- ~w(test_helper case laws), do: File.write!("test/#{file}.exs", "")
      File.write!(".plumbline.exs", "[:mutation]")
      fun.(Target.load!("sample"))
    end)
  end

  defp fake(exunit, lynx) do
    outcomes = %{"exunit" => exunit, "lynx" => lynx}

    fn "mix", ["run", "-e", _, "--", "sample", index, suite, dir], opts ->
      assert {"MIX_ENV", "test"} in opts[:env]
      status = if index == "0", do: "passed", else: Map.fetch!(outcomes, suite)
      plan = File.read!(Path.join(dir, "plan.json")) |> JSON.decode!()
      id = plan["mutation"]["id"] || "baseline"
      outcome = if status in ~w(detected proof_rejected), do: "failed", else: "passed"

      test =
        Map.merge(TestHelper.row(outcome), %{
          key: "Fixture:test example",
          requirements: ["boundary"]
        })

      result = %{
        status: status,
        total: 1,
        beam: Target.digest(index),
        id: id,
        credit: if(plan["fail_fast"] and outcome == "failed", do: "partial", else: "exact"),
        tests: [test]
      }

      result =
        cond do
          suite == "lynx" ->
            Map.put(result, :translation, Target.digest({index, :lean}))

          status == "load_error" ->
            result |> Map.drop([:tests, :total]) |> Map.put(:detail, "crash")

          true ->
            result
        end

      File.write!(Path.join(dir, "#{suite}.json"), JSON.encode!(result))
      {"", 0}
    end
  end

  defp assess do
    Project.assess(command: fn _, _, _ -> flunk("assessment launched a command") end)
  end

  test "the pilot selects one expression at a time including the first subtraction" do
    plan = Target.load!("measurement")
    [_, {_, interval}, {_, gap}, {_, change}] = plan.variants
    assert Target.apply(plan.ast, nil) == plan.ast
    assert Macro.to_string(Target.apply(plan.ast, interval)) =~ "n <= min"
    assert Macro.to_string(Target.apply(plan.ast, change)) =~ "a <= b"
    edited = Macro.to_string(Target.apply(plan.ast, gap))
    assert edited == String.replace(Macro.to_string(plan.ast), "a - b", "a + b", global: false)
  end

  defp worker_fixture(dir, run) do
    ebin = Mix.Project.compile_path()

    fixture(dir, fn plan ->
      File.write!("mix.exs", """
      Code.prepend_path(#{inspect(ebin)})
      # Include the work done in this isolated VM in the parent coverage run.
      if #{:code.which(Worker) == :cover_compiled} do
        {:ok, module} = :cover.compile_beam(Plumbline.Plugins.Mutation.Worker)
        path = Path.join(#{inspect(dir)}, System.pid() <> ".coverdata")
        System.at_exit(fn _ -> :cover.export(path, module) end)
      end
      defmodule Sample.MixProject do
        use Mix.Project
        def project, do: [app: :sample, version: "0.1.0", prune_code_paths: false]
      end
      """)

      File.write!("test/test_helper.exs", "ExUnit.start()")

      run.(plan)
      for file <- Path.wildcard(Path.join(dir, "*.coverdata")), do: :ok = :cover.import(file)
    end)
  end

  test "an isolated Mix worker detects the changed boundary and leaves the original intact", %{
    tmp_dir: dir
  } do
    worker_fixture(dir, fn plan ->
      File.write!(@target, ~S([source: "sample.ex", exunit: "test/case.exs", sites: ["a < b"]]))

      File.write!("test/case.exs", """
      defmodule SampleTest do
        use ExUnit.Case
        test "equality" do
          refute PlumblineMutationSample.lt(1, 1)
        end
      end
      """)

      original = File.read!("sample.ex")
      assert capture_io(fn -> Mutate.run(["sample"]) end) =~ "exunit detected"
      assert File.read!("sample.ex") == original

      assert [%{"exunit" => %{"status" => "passed"}}, %{"exunit" => %{"status" => "detected"}}] =
               JSON.decode!(File.read!(plan.report))["results"]

      assert hd(JSON.decode!(File.read!(plan.report))["results"])["exunit"]["reach"] ==
               %{"PlumblineMutationSample.lt/2" => "called"}
    end)
  end

  test "reports the surviving suite and keeps the other result", %{tmp_dir: dir} do
    fixture(dir, fn plan ->
      assert plan.report ==
               Path.join(Mix.Project.manifest_path(), "plumbline/mutations/sample.json")

      output = capture_io(fn -> Mutate.run_target("sample", fake("detected", "survived")) end)
      assert output =~ "exunit detected, lynx survived"
      assert output =~ plan.reviews

      assert [%{"suite" => "lynx", "reason" => "", "decision" => ""}] =
               output |> String.trim() |> String.split("\n") |> List.last() |> JSON.decode!()

      assert [%{actual: 1, status: :drift, evidence: evidence}] = assess().results
      assert [%{results: [_, %{"exunit" => %{"status" => "detected"}}]}] = evidence.reports
      report = capture_io(fn -> Climb.run(["--no-progress", "--agent", "--limit", "1"]) end)

      assert [%{"next_step" => step, "verify" => ["mix", "plumbline.mutate", "sample"]}] =
               JSON.decode!(report)["gaps"]

      assert step =~ "a < b -> a <= b survived lynx. Review test/laws.exs"
      capture_io(fn -> Mutate.run_target("sample", fake("survived", "proof_rejected")) end)
      assert [%{status: :drift, evidence: %{output: message}}] = assess().results
      assert message =~ "survived exunit"
      assert capture_io(fn -> Climb.run(["--no-progress"]) end) =~ "survived exunit"
      File.rm!(plan.report)

      assert capture_io(fn -> Climb.run(["--no-progress"]) end) =~
               "mix plumbline.mutate sample"

      assert capture_io(fn -> Climb.run(["--no-progress", "--fresh"]) end) =~
               "mix plumbline.mutate sample"

      refute File.exists?(plan.report)
    end)
  end

  test "missing, stale and incomplete evidence cannot pass", %{tmp_dir: dir} do
    fixture(dir, fn plan ->
      refute Assessment.passed?(assess())

      assert capture_io(fn -> Climb.run(["--no-progress"]) end) =~
               "mix plumbline.mutate sample"

      capture_io(fn -> Mutate.run_target("sample", fake("detected", "proof_rejected")) end)
      assert Assessment.passed?(assess())
      report = JSON.decode!(File.read!(plan.report))
      [base, row] = report["results"]

      for rows <- [
            [],
            [base],
            [base, base],
            [base, nil],
            [base, Map.delete(row, "lynx")],
            [base, put_in(row, ["exunit", "total"], 0)],
            [put_in(base, ["lynx", "status"], "proof_rejected"), row],
            [base, put_in(row, ["lynx", "translation"], base["lynx"]["translation"])],
            [base, put_in(row, ["lynx", "beam"], base["lynx"]["beam"])]
          ] do
        File.write!(plan.report, JSON.encode!(%{report | "results" => rows}))
        assert [%{status: :unknown}] = assess().results
      end

      for file <- ["sample.ex", "test/laws.exs", "test/case.exs", "test/test_helper.exs", @target] do
        File.write!(plan.report, JSON.encode!(report))
        original = File.read!(file)
        File.write!(file, original <> "\n")
        assert assess().errors["mutation.survivors"] =~ "Stale"
        File.write!(file, original)
      end
    end)
  end

  test "a failing baseline stops the run and invalidates prior evidence", %{tmp_dir: dir} do
    fixture(dir, fn plan ->
      capture_io(fn -> Mutate.run_target("sample", fake("detected", "proof_rejected")) end)

      for outcome <- [{"timeout", 124}, {"could not start", 1}] do
        capture_io(fn ->
          assert_raise Mix.Error, ~r/baseline failed/, fn ->
            Mutate.run_target("sample", fn _, args, _ ->
              assert Enum.at(args, -3) == "0"
              outcome
            end)
          end
        end)

        refute Assessment.passed?(assess())
        assert File.exists?(plan.report)
      end
    end)
  end

  test "invalid mutations and worker failures stay unknown", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      for failure <- ~w(invalid infrastructure_error timeout) do
        capture_io(fn ->
          assert_raise Mix.Error, ~r/Incomplete/, fn ->
            Mutate.run_target("sample", fake(failure, "survived"))
          end
        end)

        assert [%{status: :unknown}] = assess().results
      end
    end)
  end

  test "a load crash in the changed code needs its own review instead of voiding the target", %{
    tmp_dir: dir
  } do
    fixture(dir, fn plan ->
      output =
        capture_io(fn ->
          assert Mutate.run_target("sample", fake("load_error", "survived")) == :unreviewed
        end)

      assert output =~ ~s("decision":"load-error")
      report = JSON.decode!(File.read!(plan.report))
      assert report["summary"]["load_errors"] == 1

      assert [%{"verdict" => "load_error", "suite" => "exunit", "site" => site} | _] =
               report["survivors"]

      refute Assessment.passed?(assess())

      review = &%{site: site, suite: "exunit", decision: &1, reason: "Tests crash at load."}

      File.write!(plan.reviews, JSON.encode!([review.("test_gap")]))
      assert assess().errors["mutation.survivors"] =~ "Load-error review"

      lynx = %{site: site, suite: "lynx", decision: "equivalent", reason: "Same proof."}
      File.write!(plan.reviews, JSON.encode!([review.("load-error"), lynx]))
      assert Assessment.passed?(assess())
    end)
  end

  test "targets are literal and unambiguous", %{tmp_dir: dir} do
    assert_raise Mix.Error, ~r/Usage/, fn -> Mutate.run([]) end

    for bad <- [[], ["../other"], ["bad..path"], [".hidden"], ["name", "name"]] do
      assert_raise ArgumentError, fn -> Project.standard!("bad", mutation: [targets: bad]) end
    end

    fixture(dir, fn _ ->
      File.cp!(@target, "test/plumbline/mutations/cart.total.exs")
      assert capture_io(fn -> Mutate.run(["cart.total", "--list"]) end) =~ "m001"
      File.write!(".plumbline.exs", "[mutation: [targets: [\"sample\"]]]")
      File.write!("sample.ex", "defmodule Sample do\n def f(a,b), do: a < b and a < b\nend")
      assert assess().errors["mutation.survivors"] =~ "ambiguous"
      File.write!(@target, "raise \"this must never execute\"")
      assert assess().errors["mutation.survivors"] =~ "literal"
      File.write!(@target, "[]")
      assert_raise ArgumentError, ~r/nonempty/, fn -> Target.load!("sample") end
      assert_raise ArgumentError, fn -> Target.load!("../other") end
    end)
  end

  test "both suites load the same mutated BEAM and require a translation", %{tmp_dir: dir} do
    fixture(dir, fn plan ->
      previous = Code.compiler_options(debug_info: true, ignore_module_conflict: true)
      stats = %{total: 1, failures: 0}

      check = fn file ->
        assert plan.module.lt(2, 2)
        type = if file == "test/laws.exs", do: :laws, else: :test

        {stats,
         [
           %{
             module: Example,
             name: :"laws sample",
             tags: %{test_type: type, file: file, line: 1},
             state: nil,
             time: 1
           }
         ]}
      end

      try do
        assert %{status: "survived", beam: beam} = Worker.measure(plan, 1, "exunit", dir, check)

        assert_raise RuntimeError, ~r/did not translate/, fn ->
          Worker.measure(plan, 1, "lynx", dir, check)
        end

        File.mkdir_p!("tmp/Example/laws-sample/Elixir")
        File.write!("tmp/Example/laws-sample/Elixir/PlumblineMutationSample.lean", "sample")
        assert %{beam: ^beam, translation: hash} = Worker.measure(plan, 1, "lynx", dir, check)
        assert hash == Target.digest(["sample"])
        refute File.read!(plan.source) =~ "<="

        # A test file that calls the changed module while loading crashes inside it.
        crash = fn _ -> plan.module.lt(1, 2, 3) end
        broken = fn _ -> raise "worker setup failed" end

        assert %{status: "load_error", beam: ^beam, detail: "** (UndefinedFunctionError)" <> _} =
                 Worker.measure(plan, 1, "exunit", dir, crash)

        assert_raise RuntimeError, ~r/setup failed/, fn ->
          Worker.measure(plan, 1, "exunit", dir, broken)
        end

        assert_raise UndefinedFunctionError, fn ->
          Worker.measure(plan, 0, "exunit", dir, crash)
        end
      after
        Code.compiler_options(previous)
        Code.delete_path(dir)
        :code.purge(plan.module)
        :code.delete(plan.module)
        :code.purge(plan.module)
      end
    end)
  end

  test "formatter distinguishes test failures, proof rejection and infrastructure" do
    {:ok, state} = Worker.init(listener: self())
    test = %ExUnit.Test{name: :sample, module: Sample, tags: %{test_type: :test}, state: nil}
    {:noreply, state} = Worker.handle_cast({:test_started, test}, state)
    {:noreply, state} = Worker.handle_cast({:test_finished, test}, state)
    Worker.handle_cast({:suite_finished, %{}}, state)
    assert_receive {:results, [%{name: :sample, time: duration}]}
    assert duration >= 0
    stats = %{total: 1, failures: 0}
    assert Worker.classify([test], stats, "exunit", "baseline").status == "passed"
    assert Worker.classify([test], stats, "exunit", "site").status == "survived"
    assert Worker.classify([], stats, "exunit", "site").status == "infrastructure_error"

    for {type, failure, expected} <- [
          {:test, %ExUnit.AssertionError{}, "detected"},
          {:laws, %ExUnit.AssertionError{message: "proof for law interval failed"},
           "proof_rejected"},
          {:laws, %ExUnit.AssertionError{message: "Lean not found"}, "infrastructure_error"},
          {:test, %RuntimeError{}, "infrastructure_error"},
          {:test, %ExUnit.TimeoutError{}, "timeout"}
        ] do
      suite = if type == :laws, do: "lynx", else: "exunit"
      failed = %{tags: %{test_type: type}, state: {:failed, [{:error, failure, []}]}}
      assert Worker.classify([failed], %{stats | failures: 1}, suite, "site").status == expected
    end
  end

  test "only exceptions in the changed code get runtime credit, even with a separate timeout" do
    stats = %{total: 2, failures: 2}
    traced = {:error, %RuntimeError{}, [{Calculator, :add, 2, []}]}
    timed = {:error, %ExUnit.TimeoutError{}, []}

    tests =
      for reason <- [timed, traced], do: %{tags: %{test_type: :test}, state: {:failed, [reason]}}

    assert Worker.classify(tests, stats, "exunit", "site", [Calculator]).status == "detected"

    assert Worker.classify(tests, stats, "exunit", "site", [Other]).status ==
             "infrastructure_error"
  end

  test "discover and preview single changes without starting a worker", %{tmp_dir: dir} do
    fixture(dir, fn plan ->
      File.write!("sample.ex", "defmodule Sample do\n def f(a,b), do: a < b and a * 2 === b\nend")
      File.write!(@target, ~S([source: "sample.ex", exunit: "test/case.exs", sites: :auto]))
      found = Target.load!("sample")
      assert length(found.variants) == 9
      out = capture_io(fn -> Mutate.run(["sample", "--list"]) end)
      assert out =~ "comparison_swap < -> <="
      assert out =~ "arithmetic_swap * -> /"
      assert out =~ "!=="
      assert out =~ "and -> or"
      refute File.exists?(plan.report)
      assert out =~ "integer_shift 2 -> 3"
      File.write!("sample.ex", "defmodule Sample do\n def f, do: nil\nend")

      assert_raise Mix.Error, ~r/no mutation candidates/, fn ->
        Mutate.run(["sample", "--list"])
      end
    end)
  end

  test "survivor decisions apply to one suite and change and reject stale reviews", %{
    tmp_dir: dir
  } do
    fixture(dir, fn plan ->
      capture_io(fn -> Mutate.run_target("sample", fake("survived", "survived")) end)
      check = Plumbline.Check.new!(:required, "mutation.unreviewed", max: 0)
      standard = Config.standard!("project", [put_in(check.metadata[:provider], {Mutation, []})])

      review = fn ->
        Project.assess(standard: standard, command: fn _, _, _ -> flunk("unexpected command") end)
      end

      result = review.()
      refute Assessment.passed?(result)
      assert [%{fact: "mutation.unreviewed", actual: 2, gap: 2}] = Assessment.climb(result)
      [_, {site, _}] = plan.variants
      path = "test/plumbline/mutations/sample.reviews.json"

      decision = %{
        site: site,
        suite: "exunit",
        decision: "equivalent",
        reason: "Only distinct inputs occur."
      }

      File.write!(path, JSON.encode!([decision]))
      assert [%{"next_step" => step}] = Recommendation.gaps(review.(), standard, nil)
      assert step =~ "in lynx"
      assert [%{actual: 1, evidence: %{reports: [report]}}] = assess().results
      assert report.counts == %{"exunit" => %{"survived" => 1}, "lynx" => %{"survived" => 1}}
      assert [%{review: %{"decision" => "equivalent"}}, %{review: nil}] = report.cases
      assert [message] = report.survivors
      assert message =~ "survived lynx"
      File.write!(path, JSON.encode!([%{decision | decision: "test_gap"}]))
      assert [%{actual: 2}] = assess().results

      File.write!(
        path,
        JSON.encode!([%{decision | decision: "test_gap"}, %{decision | suite: "lynx"}])
      )

      reviewed = review.()
      assert Assessment.met?(reviewed)
      assert Assessment.passed?(reviewed)
      assert Assessment.climb(reviewed) == []
      refute Assessment.passed?(assess())

      json = JSON.encode!([decision])
      File.write!(path, String.replace(json, "{", ~s({"decision":"equivalent",)))
      assert assess().errors["mutation.survivors"] =~ "Duplicate review field"
      File.write!(path, json <> json)
      assert [%{status: :unknown}] = assess().results

      for bad <- [
            [%{decision | site: "stale"}],
            [Map.put(decision, :occurrence, 1)],
            [Map.put(decision, :unit, "Other.f/1")],
            [decision, decision],
            [%{decision | reason: ""}],
            [%{}],
            %{}
          ] do
        File.write!(path, JSON.encode!(bad))
        assert [%{status: :unknown}] = assess().results
      end
    end)
  end

  defp two_sites do
    File.write!(
      @target,
      ~S([source: "sample.ex", exunit: "test/case.exs", sites: :auto, operators: [:comparison_swap]])
    )

    Target.load!("sample")
  end

  test "a copied kill or a substituted test cannot hide a survivor", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      plan = two_sites()
      capture_io(fn -> Mutate.run_target("sample", fake("detected", "survived")) end)
      data = File.read!(plan.report) |> JSON.decode!()
      assert Assessment.passed?(assess())

      assert %{"killed" => 2, "unique" => 2} =
               data["matrix"]["exunit"]["requirements"]["boundary"]

      assert data["component"] == "sample"
      assert data["obligations"]["boundary"]["unique_mutants"] == ~w(m001 m002)
      assert data["tests"]["Fixture:test example"]["unique_kills"] == 2
      assert data["tests"]["Fixture:test example"]["obligations"] == ["boundary"]
      assert data["tests"]["Fixture:test example"]["mutation_blind"] == false
      assert %{"killed" => 2, "mutants" => 2, "score" => 1.0, "unsorted" => 0} = data["summary"]
      assert Enum.map(data["mutants"], & &1["verdict"]) == ~w(killed killed)
      assert data["problems"] == []
      assert data["survivors"] == []

      [base, one, two] = data["results"]
      run = two["exunit"]

      for bad <- [
            one["exunit"],
            %{one["exunit"] | "id" => "m002"},
            put_in(run, ["tests", Access.at(0), "name"], "other"),
            put_in(run, ["tests", Access.at(0), "outcome"], "passed"),
            %{run | "credit" => "partial"},
            %{run | "tests" => [nil]}
          ] do
        rows = [base, one, Map.put(two, "exunit", bad)]
        File.write!(plan.report, JSON.encode!(%{data | "results" => rows}))
        assert [%{status: :unknown}] = assess().results
      end
    end)
  end

  test "focus preserves IDs and the full report, and prioritizes only a matching change", %{
    tmp_dir: dir
  } do
    fixture(dir, fn _ ->
      plan = two_sites()
      execute = fake("detected", "survived")
      capture_io(fn -> Mutate.run_target("sample", execute, jobs: 2, out: "first.json") end)
      full = File.read!(plan.report)
      assert File.read!("first.json") == full

      observed = fn exe, args, opts ->
        input = Path.join(List.last(args), "plan.json") |> File.read!() |> JSON.decode!()

        if Enum.at(args, -3) != "0",
          do: send(self(), {:first, input["preferred"], input["timeout"]})

        execute.(exe, args, opts)
      end

      capture_io(fn ->
        Mutate.run_target("sample", observed,
          only: "m002",
          fail_fast: true,
          prioritize: "first.json",
          out: "one.json"
        )
      end)

      assert_received {:first, "test example", 1000}
      assert File.read!(plan.report) == full
      data = JSON.decode!(File.read!("one.json"))
      assert data["selection"] == ["m002"]
      assert data["focused"]
      assert data["summary"]["partial"] == 1
      assert is_nil(data["tests"]["Fixture:test example"]["mutation_blind"])
      assert data["tests"]["Fixture:test example"]["kills"] == 0
      assert data["matrix"]["exunit"]["blind"] == []
      assert [%{"credit" => "partial"}] = data["matrix"]["exunit"]["mutants"]
      assert data["matrix"]["exunit"]["tests"]["Fixture:test example"]["killed"] == 0
      File.write!(plan.report, JSON.encode!(data))
      refute Assessment.passed?(assess())
      assert capture_io(fn -> Mutate.run(["sample", "--list", "--only", "m002"]) end) =~ "m002"
      assert capture_io(fn -> Mutate.run(["-h"]) end) =~ "--jobs"
      assert capture_io(fn -> Mutate.run(["unknown", "--jobs", "2", "--help"]) end) =~ "--jobs"

      for flags <- [
            [only: "m003"],
            [only: "m001,m001"],
            [jobs: 0],
            [seed: -1],
            [prioritize: "first.json"],
            [timeout: -1],
            [recompile: "sample.ex"],
            [selective_recompile: true],
            [only: "m001", out: plan.report],
            [module: "Other"]
          ] do
        assert_raise Mix.Error, fn -> Mutate.run_target("sample", execute, flags) end
      end
    end)
  end

  test "resume checks the original and rejects changed, overlapping or corrupt groups", %{
    tmp_dir: dir
  } do
    fixture(dir, fn _ ->
      plan = two_sites()
      execute = fake("detected", "survived")

      log =
        capture_io(fn ->
          Mutate.run_target("sample", execute, checkpoint: true, max_mutants_per_worker: 1)
        end)

      [_, checkpoint] = Regex.run(~r/Checkpoint (.+)/, log)
      [a, b] = Path.wildcard(Path.join(checkpoint, "group-*.json"))

      original = fn exe, args, opts ->
        assert Enum.at(args, -3) == "0"
        send(self(), :baseline)
        execute.(exe, args, opts)
      end

      capture_io(fn -> Mutate.run_target("sample", original, resume: checkpoint, jobs: 2) end)
      assert_received :baseline
      assert_received :baseline
      assert File.regular?(plan.report)
      assert Assessment.passed?(assess())

      for opts <- [[seed: 8], [timeout: 8], [only: "m001"]] do
        capture_io(fn ->
          assert_raise Mix.Error, ~r/changed/, fn ->
            Mutate.run_target("sample", original, [resume: checkpoint] ++ opts)
          end
        end)
      end

      seeded =
        capture_io(fn ->
          Mutate.run_target("sample", execute,
            seed: 41,
            checkpoint: true,
            max_mutants_per_worker: 1
          )
        end)

      [_, other] = Regex.run(~r/Checkpoint (.+)/, seeded)
      changed = Path.join(other, Path.basename(b))

      for {bad, reason} <- [
            {File.read!(changed), ~r/Corrupt/},
            {File.read!(a), ~r/overlapping/},
            {"{}", ~r/Corrupt/},
            {"!", ~r/Unreadable/}
          ] do
        File.write!(b, bad)

        capture_io(fn ->
          assert_raise Mix.Error, reason, fn ->
            Mutate.run_target("sample", original, resume: checkpoint)
          end
        end)
      end
    end)
  end

  test "an interrupted group never counts as a verified result", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      plan = two_sites()
      execute = fake("detected", "survived")

      interrupt = fn exe, args, opts ->
        if Enum.at(args, -3) == "2", do: refute_receive(:resume, 50)
        execute.(exe, args, opts)
      end

      capture_io(fn ->
        assert_raise Mix.Error, ~r/timed out/, fn ->
          Mutate.run_target("sample", interrupt, max_runtime: 40)
        end
      end)

      refute JSON.decode!(File.read!(plan.report))["verified_original"]
      refute Assessment.passed?(assess())
    end)
  end

  test "reviews resolve the original unit and occurrence before focus", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      plan = two_sites()
      File.write!("sample.ex", "defmodule Sample do\n def f(a,b), do: a < b and a < b\nend")
      execute = fake("survived", "survived")
      capture_io(fn -> Mutate.run_target("sample", execute) end)

      decision = %{
        unit: "Sample.f/2",
        from: "<",
        to: "<=",
        suite: "exunit",
        decision: "equivalent",
        reason: "Only unequal pairs are valid."
      }

      File.write!(plan.reviews, JSON.encode!([decision]))
      assert [%{status: :unknown}] = assess().results
      File.write!(plan.reviews, JSON.encode!([Map.put(decision, :occurrence, 2)]))
      assert [%{actual: 3}] = assess().results
      capture_io(fn -> Mutate.run_target("sample", execute, only: "m001") end)
      capture_io(fn -> Mutate.run_target("sample", execute, only: "m003") end)

      wildcard = %{
        unit: "Sample.f/2",
        mutation: "*",
        suite: "exunit",
        decision: "unpromised",
        reason: "No specified behavior."
      }

      File.write!(plan.reviews, JSON.encode!([wildcard]))
      assert [%{actual: 4, evidence: %{reports: [%{cases: cases}]}}] = assess().results
      assert Enum.map(cases, & &1.review["decision"]) == List.duplicate("unpromised", 4)

      exception = %{
        target: "Sample.f/2",
        decision: "decision-hole",
        suite: "exunit",
        reason: "Order unspecified."
      }

      File.write!(plan.reviews, JSON.encode!([exception]))
      assert [%{actual: 4, evidence: %{reports: [%{cases: open}]}}] = assess().results
      assert Enum.map(open, & &1.review["decision"]) == List.duplicate("decision-hole", 4)
      File.write!(plan.reviews, JSON.encode!([%{exception | decision: "equivalent"}]))
      assert [%{status: :unknown}] = assess().results

      first = %{
        at: "sample.ex:2:20",
        mutation: "<",
        suite: "exunit",
        operator: "comparison_swap",
        decision: "log-only",
        reason: "Only logged."
      }

      [_, {_, edit} | _] = Target.load!("sample").variants
      first = %{first | at: Mutant.at(edit), mutation: Mutant.mutation(edit)}
      File.write!(plan.reviews, JSON.encode!([first]))
      assert [%{actual: 4, evidence: %{reports: [%{cases: [reviewed | _]}]}}] = assess().results
      assert reviewed.review["decision"] == "log-only"
      File.write!(plan.reviews, JSON.encode!([%{first | at: "unknown"}]))

      capture_io(fn ->
        assert_raise Mix.Error, ~r/Stale/, fn ->
          Mutate.run_target("sample", execute, only: "m003")
        end
      end)
    end)
  end

  test "an invalid automatic change has no credit and a timeout needs its own review", %{
    tmp_dir: dir
  } do
    fixture(dir, fn _ ->
      plan = two_sites()
      run = fake("detected", "survived")

      partial = fn exe, args, opts ->
        result = run.(exe, args, opts)
        file = Path.join(List.last(args), "exunit.json")
        data = JSON.decode!(File.read!(file))

        changed =
          case data["id"] do
            "m001" ->
              %{id: "m001", status: "invalid", detail: "illegal guard"}

            "m002" ->
              data
              |> Map.put("status", "timeout")
              |> put_in(["tests", Access.at(0), "outcome"], "timeout")

            _ ->
              data
          end

        File.write!(file, JSON.encode!(changed))
        result
      end

      capture_io(fn -> assert Mutate.run_target("sample", partial) == :unreviewed end)
      report = JSON.decode!(File.read!(plan.report))

      assert %{"invalid" => 1, "timeouts" => 1, "score" => +0.0, "unsorted" => 1} =
               report["summary"]

      assert [%{"id" => "m002", "site" => site, "verdict" => "timeout"}] = report["survivors"]
      assert report["obligations"]["boundary"]["killed"] == 0
      assert report["tests"]["Fixture:test example"]["mutation_blind"] == true
      assert [%{status: :drift, actual: 1}] = assess().results
      decision = %{site: site, suite: "exunit", decision: "equivalent", reason: "Hung"}
      File.write!(plan.reviews, JSON.encode!([decision]))
      assert [%{status: :unknown}] = assess().results
      File.write!(plan.reviews, JSON.encode!([%{decision | decision: "timeout"}]))
      assert [%{status: :drift, actual: 1}] = assess().results
      capture_io(fn -> assert Mutate.run_target("sample", partial) == :ok end)
    end)
  end

  test "explicit sites in different files have distinct review addresses", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      File.write!(
        "other.ex",
        "defmodule PlumblineMutationOther1 do\n def lt(a,b), do: a < b\nend"
      )

      File.write!(
        @target,
        ~S([source: ["sample.ex", "other.ex"], exunit: "test/case.exs", sites: [{"a < b",1}, {"a < b",2}]])
      )

      plan = Target.load!("sample")
      [_, {first, _}, {second, _}] = plan.variants
      assert first =~ "sample.ex:"
      assert second =~ "other.ex:"
      capture_io(fn -> Mutate.run_target("sample", fake("survived", "survived")) end)

      File.write!(
        plan.reviews,
        JSON.encode!([
          %{site: second, suite: "exunit", decision: "equivalent", reason: "Unequal only."}
        ])
      )

      assert [%{status: :drift, actual: 1, evidence: %{output: message}}] = assess().results
      assert message =~ first
      refute message =~ second
    end)
  end

  test "a different original BEAM cannot seal a group even if all cases pass", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      plan = two_sites()
      run = fake("detected", "survived")
      counter = :counters.new(1, [])

      substitute = fn exe, args, opts ->
        result = run.(exe, args, opts)
        if Enum.at(args, -3) == "0", do: :counters.add(counter, 1, 1)

        if :counters.get(counter, 1) == 2 do
          path = Path.join(List.last(args), "exunit.json")
          data = JSON.decode!(File.read!(path))
          File.write!(path, JSON.encode!(%{data | "beam" => Target.digest(:other)}))
        end

        result
      end

      output =
        capture_io(fn ->
          assert_raise Mix.Error, ~r/Original exunit code or cases changed/, fn ->
            Mutate.run_target("sample", substitute, checkpoint: true)
          end
        end)

      [_, checkpoint] = Regex.run(~r/Checkpoint (.+)/, output)
      assert Path.wildcard(Path.join(checkpoint, "group*")) == []
      refute JSON.decode!(File.read!(plan.report))["verified_original"]
      refute Assessment.passed?(assess())
    end)
  end

  test "identical list elements can produce the same program at different sites", %{tmp_dir: dir} do
    fixture(dir, fn _ ->
      File.write!("sample.ex", "defmodule Sample do\n def pair, do: [1, 1]\nend")

      File.write!(
        @target,
        ~S([source: "sample.ex", exunit: "test/case.exs", operators: [:element_removal]])
      )

      plan = Target.load!("sample")
      [_, {first, _}, {second, _}] = plan.variants
      refute first == second
      run = fake("detected", "survived")

      same = fn exe, args, opts ->
        result = run.(exe, args, opts)

        if Enum.at(args, -3) == "2" do
          path = Path.join(List.last(args), "exunit.json")
          data = JSON.decode!(File.read!(path))
          File.write!(path, JSON.encode!(%{data | "beam" => Target.digest("1")}))
        end

        result
      end

      capture_io(fn -> assert Mutate.run_target("sample", same) == :ok end)
      assert Assessment.passed?(assess())
      report = JSON.decode!(File.read!(plan.report))
      assert report["summary"]["killed"] == 2
      [base | rows] = report["results"]
      original = put_in(base, ["exunit", "beam"], Target.digest("1"))
      File.write!(plan.report, JSON.encode!(%{report | "results" => [original | rows]}))
      assert [%{status: :unknown}] = assess().results
    end)
  end

  test "the worker reconstructs the original ID from its copy and rejects a different edit", %{
    tmp_dir: dir
  } do
    fixture(dir, fn _ ->
      plan = two_sites()
      [_, _, {_, edit}] = plan.variants

      input = %{
        "overrides" => %{"modules" => ["PlumblineMutationSample"]},
        "mutation" => Mutant.to_map(edit),
        "timeout" => 2100,
        "seed" => 5
      }

      rebuilt = Target.worker!("sample", 2, input)
      assert rebuilt.variants == plan.variants
      assert rebuilt.seed == 5
      assert rebuilt.timeout == 2100

      assert_raise ArgumentError, ~r/selection changed/, fn ->
        Target.worker!("sample", 1, input)
      end
    end)
  end

  test "rank called gaps first and keep control detections separate from credit", %{tmp_dir: dir} do
    worker_fixture(dir, fn plan ->
      assert_raise ArgumentError, ~r/separate/, fn ->
        Target.load!("sample", controls: ["test/case.exs"])
      end

      File.write!(
        @target,
        ~S([source: "sample.ex", exunit: "test/case.exs", controls: "test/control.exs", sites: ["a < b", "x < y", "i < j"]])
      )

      File.write!("sample.ex", """
      defmodule Sample do
        def unused(a,b), do: a < b
        def covered(x,y), do: x < y
        def missed(i,j), do: i < j
      end
      """)

      File.write!("test/case.exs", """
      defmodule PrimaryTest do
        use ExUnit.Case
        test "distinct" do
          assert Sample.covered(1,2)
          assert Sample.missed(1,2)
        end
      end
      """)

      File.write!("test/control.exs", """
      defmodule ControlTest do
        use ExUnit.Case
        test "equal", do: refute Sample.covered(1,1)
      end
      """)

      output = capture_io(fn -> assert catch_exit(Mutate.run(["sample"])) == {:shutdown, 1} end)
      assert output =~ "failing control ControlTest:test equal"
      report = JSON.decode!(File.read!(plan.report))
      assert report["summary"]["killed"] == 0

      assert [
               %{"id" => "m003", "control" => "survived", "reach" => "called"},
               %{"id" => "m002", "control" => "detected", "failed" => ["ControlTest:test equal"]},
               %{"id" => "m001", "reach" => "uncalled"}
             ] = report["survivors"]

      assert [%{status: :drift, actual: 3}] = assess().results
      assert capture_io(fn -> Climb.run(["--no-progress"]) end) =~ "i < j"

      [base, mutant | rest] = report["results"]

      for bad <- [
            Map.delete(mutant, "control"),
            put_in(mutant, ["control", "beam"], base["control"]["beam"])
          ] do
        File.write!(plan.report, JSON.encode!(%{report | "results" => [base, bad | rest]}))
        assert [%{status: :unknown}] = assess().results
      end

      File.write!("test/control.exs", "# changed")
      assert assess().errors["mutation.survivors"] =~ "Stale"
    end)
  end
end
