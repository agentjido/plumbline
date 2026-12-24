defmodule Plumbline.Plugins.TestSuiteTest do
  use Plumbline.BehaviorCase, async: false
  alias Plumbline.{Assessment, Config, Project, Recommendation}
  alias Plumbline.Plugins.Mix.Test
  alias Plumbline.Plugins.Mix.Test.{Coverage, Events}

  @moduletag :tmp_dir

  requirement "an excluded case is not a pass" do
    assert Events.read("No tests") ==
             {:error,
              "Missing or incomplete ExUnit evidence. Check the test formatter and rerun the suite."}

    assert {:error, _} = Events.read(~s(PLUMBLINE_EXUNIT {"total":1,"cases":[]}))
    assert {:error, _} = Events.read(TestHelper.encode([%{}]))
    row = TestHelper.row(:passed)
    assert {:error, _} = Events.read(TestHelper.encode([row, row]))
    assert {:error, _} = Events.read(TestHelper.encode([]) <> "\n" <> TestHelper.encode([]))

    # Excluded and skipped variants of a parameterized module carry no parameters.
    for outcome <- [:excluded, :skipped] do
      variant = TestHelper.row(outcome)
      assert {:ok, [_, _, _]} = Events.read(TestHelper.encode([variant, variant, row]))
    end
  end

  test "excluded parameterized variants from a real ExUnit run are distinct cases", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "variant_test.exs"), """
    defmodule VariantTest do
      use ExUnit.Case, parameterize: [%{n: 1}, %{n: 2}]
      @tag :slow
      test "variant", %{n: n}, do: assert(n > 0)
    end
    """)

    for exclude <- [[], [:slow]] do
      script = """
      ExUnit.start(autorun: false, formatters: [#{inspect(Events)}], exclude: #{inspect(exclude)})
      Code.require_file("variant_test.exs")
      ExUnit.run()
      """

      paths = Enum.flat_map(:code.get_path(), &["-pa", to_string(&1)])
      {output, 0} = System.cmd("elixir", paths ++ ["-e", script], cd: dir)
      assert {:ok, [_, _]} = Events.read(output)
    end
  end

  scenario "Test suite", "capture the outcome" do
    tags = %{file: Path.expand("test/sample_test.exs"), line: 8, load: true, test_pid: self()}

    for {state, outcome} <- [
          {nil, :passed},
          {{:failed, []}, :failed},
          {{:skipped, ""}, :skipped},
          {{:excluded, ""}, :excluded},
          {{:invalid, nil}, :invalid}
        ] do
      test = %{module: Sample, name: :"test name", state: state, tags: tags, time: 812}
      item = Events.row(test)
      assert %{module: "Sample", line: 8, tags: %{"load" => true}, outcome: ^outcome} = item
      assert item.file == "test/sample_test.exs"
      assert item.name == "test name"
      refute Map.has_key?(item.tags, "test_pid")
    end
  end

  defp run(checks, output, code \\ 0, only \\ nil) do
    standard = Config.standard!("project", checks)
    standard = if only, do: Config.focus!(standard, only), else: standard

    command = fn "mix", args, _ ->
      send(self(), {:run, args})
      {output, code}
    end

    result = Project.assess(standard: standard, command: command)
    assert_received {:run, _}
    refute_received {:run, _}
    {result, Recommendation.gaps(result, standard, nil)}
  end

  test "focused suites and behavior require the shared test command to succeed" do
    checks = [
      :format,
      test_suite: [cart: [tag: :cart]],
      behavior: [requirements: ["total"], features: []]
    ]

    output = TestHelper.encode([TestHelper.row(:passed, %{cart: true, requirement: "total"})])

    for selector <- ~w(test_suite behavior test_suite.cart behavior.requirement_total) do
      {passed, []} = run(checks, output, 0, selector)
      assert Assessment.met?(passed)

      {failed, [gap]} = run(checks, output, 1, selector)
      refute Assessment.passed?(failed)

      assert [%{fact: "test", actual: 1}, %{status: :unknown, blocked_by: ["project.test"]}] =
               failed.results

      assert gap["id"] == "project.test"
    end
  end

  test "an explicit test must precede the suite in a named branch" do
    checks = [cart: [{:test_suite, totals: [tag: :cart]}, :test]]

    assert_raise ArgumentError, ~r/Move cart.test before cart.test_suite.totals/, fn ->
      Config.standard!("project", checks)
    end

    {result, [gap]} =
      run([cart: [:test, test_suite: [totals: [tag: :cart]]]], "no events", 1, "totals")

    assert [test, %{blocked_by: ["project.cart.test"]}] = result.results
    assert test.evidence.output == "no events"
    assert gap["id"] == "project.cart.test"
  end

  test "an unrelated failure blocks verification while preserving the ExUnit evidence" do
    checks = [:test, test_suite: [cart: [tag: :cart]]]
    cases = [TestHelper.row(:passed, %{cart: true}), %{TestHelper.row(:failed) | line: 27}]
    {result, [gap]} = run(checks, TestHelper.encode(cases), 2, "cart")
    refute Assessment.passed?(result)

    assert [%{status: :drift} = test, %{fact: "test_suite.cart", blocked_by: ["project.test"]}] =
             result.results

    assert [%{"outcome" => "passed"}, %{"outcome" => "failed"}] = test.evidence.cases
    assert gap["next_step"] =~ "test/example_test.exs:27"
  end

  test "coverage, named requirements, Gherkin, lessons and suites read one set of cases", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      File.mkdir_p!("features")

      File.write!("features/amount.feature", """
      Feature: Amount
        Scenario: accept
          Given a limit
          When the amount is equal
          Then accept it
        Scenario: reject
          Given a limit
          And an amount
          When it exceeds the limit
          Then reject it
      """)

      lesson = "examples/01_start/01_01_intro"
      File.mkdir_p!(lesson)
      path = lesson <> "/run_test.exs"
      File.write!(path, "")

      checks = [
        :test,
        Test.coverage(90),
        :examples,
        test_suite: [
          money: [file: "test/example_test.exs", tag: :money, min: 2],
          allow: [scenario: "accept", tags: [feature: "Amount"]]
        ],
        behavior: [requirements: ["limits"]]
      ]

      cases = [
        TestHelper.row(:passed, %{
          money: true,
          requirement: "limits",
          feature: "Amount",
          scenario: "accept"
        }),
        %{
          TestHelper.row(:passed, %{money: true, feature: "Amount", scenario: "reject"})
          | line: 20
        },
        %{TestHelper.row(:passed) | file: path}
      ]

      report =
        TestHelper.encode(cases) <>
          "\nPLUMBLINE_LINES 8 10\nPLUMBLINE_FILES " <>
          JSON.encode!([%{file: "lib/amount.ex", ranges: ["5-6"], missed: 2}])

      {result, [gap]} = run(checks, report)
      assert length(result.results) == 8
      assert gap["fact"] == "coverage"
      assert gap["next_step"] =~ "Cover 1 more line."
      assert gap["next_step"] =~ "lib/amount.ex lines 5-6"
      assert hd(result.results).evidence.cases |> length() == 3
      assert List.last(result.results).evidence.selection.steps |> length() == 4

      {_, gaps} = run(checks, TestHelper.encode([hd(cases)]) <> "\nPLUMBLINE_LINES 9 10")

      assert Enum.map(gaps, & &1["fact"]) ==
               ~w(examples.lesson_01_01_intro test_suite.money behavior.scenario_amount_reject)

      assert hd(gaps)["next_step"] =~ path
    end)
  end

  test "every selected test must run and pass even when the floor is met" do
    checks = [test_suite: [ready: [tag: :smoke, min: 1]]]

    for outcome <- [:skipped, :excluded, :failed, :invalid] do
      cases = [
        TestHelper.row(:passed, %{smoke: true}),
        %{TestHelper.row(outcome, %{smoke: true}) | line: 13}
      ]

      {result, [gap]} = run(checks, TestHelper.encode(cases))
      refute Assessment.passed?(result)
      assert [%{fact: "test"}, %{fact: "test_suite.ready"} = suite] = result.results
      assert suite.status == if(outcome in [:failed, :invalid], do: :unknown, else: :drift)

      assert gap["fact"] ==
               if(outcome in [:failed, :invalid], do: "test", else: "test_suite.ready")

      assert gap["next_step"] =~ Atom.to_string(outcome)
      assert gap["next_step"] =~ "test/example_test.exs:13"
    end

    {result, _} = run([:test | checks], "", 0)
    assert Enum.map(result.results, & &1.status) == [:unknown, :unknown]
    {result, _} = run([:test], TestHelper.encode([TestHelper.row(:failed)]))
    assert [%{status: :drift}] = result.results
    {result, _} = run([:test], TestHelper.encode([TestHelper.row(:excluded)]))
    assert [%{status: :unknown}] = result.results
  end

  test "bad declarations cannot silently remove requirements", %{tmp_dir: dir} do
    file = Path.join(dir, "invalid.feature")

    for text <- [
          "",
          "Feature: Go\nScenario: claim\nThen win",
          "Feature: Go\nScenario Outline: unsupported"
        ] do
      File.write!(file, text)

      assert_raise ArgumentError, fn ->
        Config.standard!("project", behavior: [features: [file]])
      end
    end

    assert_raise ArgumentError, fn -> Config.standard!("project", test_suite: [bad: [min: 0]]) end
  end

  test "unfinished test events and malformed coverage reports cannot pass" do
    {:ok, state} = Events.init([])
    {:noreply, state} = Events.handle_cast({:test_started, :test}, state)

    output =
      ExUnit.CaptureIO.capture_io(fn -> Events.handle_cast({:suite_finished, %{}}, state) end)

    assert {:error, _} = Events.read(output)
    assert Events.clean("diagnostic" <> output) == "diagnostic"

    for json <- ["{", "[{}]", "[]\nPLUMBLINE_FILES []"] do
      assert {nil, _} = Coverage.reading("PLUMBLINE_LINES 1 1\nPLUMBLINE_FILES " <> json)
    end
  end

  test "different suite filters with a shared fact fail before execution" do
    standard =
      Config.standard!("project",
        a: [test_suite: [sample: [tag: :one]]],
        b: [test_suite: [sample: [tag: :two]]]
      )

    assert_raise ArgumentError, ~r/multiple plugins supply fact/, fn ->
      Project.assess(standard: standard, command: fn _, _, _ -> flunk("should not run") end)
    end
  end

  test "rank by uncovered lines and condense contiguous ranges" do
    files =
      Coverage.rank(%{
        {Test, 1} => 0,
        {Test, 2} => 0,
        {Test, 3} => 1,
        {Test, 5} => 0,
        {Events, 7} => 0
      })

    assert [%{ranges: ["1-2", "5"], missed: 3}, %{ranges: ["7"]}] = files
  end

  test "a minimum applies in each named file after filtering tags and includes run once" do
    files = ~w(test/cart_test.exs test/replay_test.exs)

    checks = [
      test_suite: [billing: [files: files, tag: :bill, include: [:replay, "replay"], min: 2]]
    ]

    rows =
      for file <- files,
          n <- 1..2,
          do: %{TestHelper.row(:passed, %{bill: true}) | file: file, line: n}

    [first | rest] = rows

    for more <- [[], [Test.coverage(80)]] do
      standard = Config.standard!("project", [:test] ++ more ++ checks)

      command = fn "mix", args, _ ->
        send(self(), {:command, args})
        {TestHelper.encode(rows) <> "\nPLUMBLINE_LINES 10 10", 0}
      end

      assert Assessment.passed?(Project.assess(standard: standard, command: command))
      assert_received {:command, args}
      assert Enum.take(args, -2) == ["--include", "replay"]
      assert Enum.count(args, &(&1 == "--include")) == 1

      if more != [] do
        focused = Config.focus!(standard, "coverage")
        assert Enum.map(focused.checks, & &1.fact) == ["test", "coverage"]
        assert Assessment.passed?(Project.assess(standard: focused, command: command))
        assert_received {:command, ^args}
      end

      refute_received {:command, _}
    end

    {failed, [gap]} = run(checks, TestHelper.encode([%{first | tags: %{bill: false}} | rest]))
    refute Assessment.passed?(failed)
    assert gap["next_step"] =~ hd(files)
    assert gap["next_step"] =~ "at least 2"

    for bad <- [
          [files: []],
          [file: hd(files), files: files],
          [files: [nil]],
          [files: files, include: ["--only"]],
          [files: files, include: :all]
        ] do
      assert_raise ArgumentError, fn -> Config.standard!("p", test_suite: [invalid: bad]) end
    end
  end

  test "strict scenario counts apply to each whole file in the shared run" do
    files = ~w(test/cart_test.exs test/bill_test.exs)
    checks = [test_suite: [cart: [files: files, scenarios: %{"pay" => 2, "refund" => 1}]]]

    rows =
      for file <- files,
          {name, n} <- Enum.with_index(~w(pay pay refund other), 1),
          do: %{TestHelper.row(:passed, %{scenario: name}) | file: file, line: n}

    {result, []} = run(checks, TestHelper.encode([TestHelper.row(:passed) | rows]))
    assert Assessment.met?(result)

    for outcome <- [:excluded, :skipped] do
      changed = List.update_at(rows, 0, &%{&1 | outcome: outcome})
      {result, [gap]} = run(checks, TestHelper.encode(changed), 0, "test_suite.cart")
      refute Assessment.passed?(result)
      assert gap["next_step"] =~ ~s(scenario "pay" in test/cart_test.exs. Found 1)
    end

    {_, [gap]} = run(checks, TestHelper.encode(Enum.take(rows, 4)))
    assert gap["next_step"] =~ "test/bill_test.exs"
  end

  test "strict mode catches untagged tests even when the count is met" do
    file = "test/example_test.exs"
    checks = [test_suite: [cart: [file: file, scenarios: %{"pay" => 1}]]]
    paid = TestHelper.row(:passed, %{scenario: "pay"})

    for tags <- [%{}, %{scenario: " "}, %{scenario: true}] do
      extra = %{TestHelper.row(:passed, tags) | line: 27}
      {_, [gap]} = run(checks, TestHelper.encode([paid, extra]))
      assert gap["next_step"] =~ "test/example_test.exs:27"
      assert gap["verify"] == ~w(mix plumbline --only test_suite.cart)
    end
  end

  test "strict scenarios need a file, positive counts and no case filters" do
    limits = %{"pay" => 1}

    for opts <- [
          [scenarios: limits],
          [file: "f", tag: :unit, scenarios: limits],
          [file: "f", scenario: "pay", scenarios: limits],
          [file: "f", scenarios: %{}],
          [file: "f", scenarios: %{"pay" => 0}],
          [file: "f", scenarios: %{" " => 1}]
        ] do
      assert_raise ArgumentError, ~r/:scenarios/, fn ->
        Config.standard!("p", test_suite: [cart: opts])
      end
    end
  end
end
