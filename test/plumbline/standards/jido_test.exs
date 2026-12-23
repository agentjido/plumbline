defmodule Plumbline.Standards.JidoTest do
  use ExUnit.Case

  alias __MODULE__.{App, Helper}
  alias Plumbline.{Assessment, Config, Project, Recommendation}
  alias Plumbline.Plugins.Mix.Test.Coverage

  test "coverage excludes test/support and project exclusions from totals and file rankings" do
    for {mod, file} <- [{Helper, "test/support/sub/helper.ex"}, {App, "test/supporting/app.ex"}] do
      Code.compile_string("defmodule #{inspect(mod)} do end", Path.expand(file))

      on_exit(fn ->
        :code.purge(mod)
        :code.delete(mod)
      end)
    end

    rows = [
      {{App, 0}, {1, 0}},
      {{App, 1}, {0, 1}},
      {{App, 1}, {1, 0}},
      {{App, 2}, {0, 1}},
      {{Helper, 1}, {1, 0}},
      {{Helper, 2}, {0, 1}},
      {{Generated, 1}, {1, 0}},
      {{App.Support, 2}, {1, 0}}
    ]

    assert {1, 2, [%{file: "test/supporting/app.ex", ranges: ["2"]}]} =
             Coverage.summarize(rows, [App, Helper, Generated, App.Support], [
               Generated,
               ~r/Support$/
             ])
  end

  defp assess(reading, declarations \\ [:jido]) do
    command = fn
      "mix", ["run", "--no-start", "-e", "Plumbline.Plugins.Mix.Test.Coverage.run()"], opts ->
        assert opts[:env] == [{"MIX_ENV", "test"}]
        send(self(), :suite)
        TestHelper.output(reading)

      "mix", ["test" | _], _ ->
        flunk("the suite must run only once")

      "mix", _, _ ->
        {"", 0}
    end

    standard = Config.standard!("project", declarations)
    checks = Enum.filter(standard.checks, &(&1.required and &1.fact in ["test", "coverage"]))
    result = Project.assess(standard: %{standard | checks: checks}, command: command)
    assert_received :suite
    refute_received :suite
    result
  end

  test "the floor includes 90 percent and compares line counts before rounding" do
    assert Assessment.passed?(assess({"PLUMBLINE_LINES 9 10", 0}))
    result = assess({"PLUMBLINE_LINES 899 1000", 0})
    refute Assessment.passed?(result)

    assert [%{id: "project.coverage", actual: 89.9, gap: 0.1, target: %{min: 90}}] =
             Assessment.climb(result)

    refute Assessment.passed?(assess({"PLUMBLINE_LINES 89999 100000", 0}))
  end

  test "a project can raise the floor but cannot lower it" do
    result = assess({"PLUMBLINE_LINES 9 10", 0}, jido: [coverage: 95])
    assert [%{target: %{min: 95}, gap: 5.0}] = Assessment.climb(result)

    for threshold <- [89.9, 101, "90"] do
      assert_raise ArgumentError, ~r/Jido coverage/, fn ->
        Config.standard!("project", jido: [coverage: threshold])
      end
    end
  end

  test "failed tests block coverage even when a total was printed" do
    result = assess({"PLUMBLINE_LINES 10 10", 2})
    assert [%{id: "project.test", actual: 2}] = Assessment.climb(result)
    assert %{status: :unknown, blocked_by: ["project.test"]} = List.last(result.results)
  end

  test "a missing or invalid total cannot pass" do
    for output <- [
          "",
          "PLUMBLINE_LINES 0 0",
          "PLUMBLINE_LINES 11 10",
          "PLUMBLINE_LINES 9 10\nPLUMBLINE_LINES 10 10"
        ] do
      result = assess({output, 0})
      refute Assessment.passed?(result)
      assert [%{id: "project.coverage", action: :investigate}] = Assessment.climb(result)
    end
  end

  test "the default still uses the ExUnit formatter without coverage" do
    command = fn
      "mix", ["test", "--formatter" | _], _ -> TestHelper.output({"", 0})
      "mix", [task | _], _ when task in ["compile", "format"] -> {"", 0}
    end

    standard = Config.standard!("project", [:plumbline_default])
    result = Project.assess(standard: standard, command: command)
    assert Enum.map(result.results, & &1.fact) == ~w(compile format test)
    assert Assessment.passed?(result)
  end

  defp jido, do: Config.standard!("project", [:jido])

  defp test_checks(standard) do
    checks =
      for %{metadata: %{provider: {Plumbline.Plugins.Mix.Test, _}}} = c <- standard.checks, do: c

    %{standard | checks: checks}
  end

  defp run_cases(standard, cases) do
    command = fn "mix", args, _ ->
      send(self(), {:suite, args})
      {TestHelper.encode(cases) <> "\nPLUMBLINE_LINES 10 10", 0}
    end

    result = Project.assess(standard: standard, command: command)
    assert_received {:suite, _}
    refute_received {:suite, _}
    result
  end

  @tag :tmp_dir
  test "contracts are a goal until declared and every tagged case must pass", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      standard = Config.focus!(jido(), "behavior")

      assert Enum.map(standard.checks, & &1.fact) ==
               ~w(test behavior.unverified behavior.contracts)

      ordinary = TestHelper.row(:passed)
      empty = run_cases(standard, [ordinary])
      assert Assessment.passed?(empty)
      assert [gap] = Recommendation.gaps(empty, standard, nil)
      assert gap["id"] == "project.goals.behavior.contracts"
      assert gap["prompt"] =~ "Plumbline.BehaviorCase"
      assert gap["verify"] == ~w(mix plumbline --only behavior)

      for tags <- [%{requirement: "limits"}, %{feature: "Limit", scenario: "inclusive"}] do
        contract = %{TestHelper.row(:passed, tags) | line: 23}
        assert Assessment.met?(run_cases(standard, [ordinary, contract]))

        for status <- [:skipped, :excluded, :failed] do
          result = run_cases(standard, [ordinary, %{contract | outcome: status}])
          refute Assessment.passed?(result)
          assert [gap] = Recommendation.gaps(result, standard, nil)
          assert gap["next_step"] =~ "test/example_test.exs:23"
        end
      end
    end)
  end

  @tag :tmp_dir
  test "only existing features and numbered lessons add requirements to the shared run", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      refute Enum.any?(jido().checks, &String.starts_with?(&1.fact, "examples."))

      assert_raise ArgumentError, ~r/numbered lessons/, fn ->
        Config.standard!("p", [:examples])
      end

      File.mkdir_p!("features")

      File.write!("features/cart.feature", """
      Feature: Cart
        Scenario: total
          Given a cart
          When I add an item
          Then the total changes
      """)

      lesson = "examples/01_intro/01_01_cart"
      File.mkdir_p!(lesson)

      scenario = TestHelper.row(:passed, %{feature: "Cart", scenario: "total"})
      missing = run_cases(test_checks(jido()), [TestHelper.row(:passed)])
      refute Assessment.passed?(missing)

      assert Enum.map(Assessment.climb(missing), & &1.fact) ==
               ~w(behavior.scenario_cart_total examples.lesson_01_01_cart)

      file = Path.join(lesson, "cart_test.exs")
      File.write!(file, "")
      lessons = Config.focus!(jido(), "examples")
      assert Enum.map(lessons.checks, & &1.fact) == ~w(test examples.lesson_01_01_cart)

      assert [%{fact: "package_rules.examples"}] =
               Config.focus!(jido(), "package_rules.examples").checks

      standard = test_checks(jido())
      example = %{TestHelper.row(:passed) | file: file}
      assert Assessment.met?(run_cases(standard, [scenario, example]))
      refute Assessment.passed?(run_cases(standard, [scenario, %{example | outcome: :excluded}]))

      assert_raise ArgumentError, ~r/Move project.test before project.examples/, fn ->
        Config.standard!("project", [:examples, :jido, :behavior])
      end

      repeated = Config.standard!("project", [:jido, :examples, :behavior]) |> test_checks()
      assert length(repeated.checks) == length(standard.checks)
      skipped = run_cases(repeated, [%{scenario | outcome: :skipped}, example])
      assert [%{fact: "behavior.scenario_cart_total"}] = Assessment.climb(skipped)

      assert_raise ArgumentError, ~r/duplicate check ID/, fn ->
        Config.standard!("project", [:examples, :examples])
      end
    end)
  end

  @tag :tmp_dir
  test "mutation setup comes before survivor review and neither starts a worker", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      standard = Config.focus!(jido(), "mutation")

      assess = fn ->
        Project.assess(standard: standard, command: fn _, _, _ -> flunk("unexpected command") end)
      end

      empty = assess.()
      assert Assessment.passed?(empty)
      assert empty.errors == %{}
      assert [gap] = Recommendation.gaps(empty, standard, nil)
      assert gap["fact"] == "mutation.targets"
      assert gap["prompt"] =~ "test/plumbline/mutations/"

      File.mkdir_p!("test/plumbline/mutations")

      File.write!(
        "test/plumbline/mutations/price.exs",
        ~S([source: "price.ex", exunit: "test/price_test.exs", sites: :auto])
      )

      File.write!("price.ex", "defmodule Price do\n def free?(n), do: n == 0\nend")
      for path <- ~w(test/test_helper.exs test/price_test.exs), do: File.write!(path, "")
      result = assess.()
      assert Assessment.passed?(result)
      assert [%{status: :met, actual: 1}, %{status: :unknown}] = result.results
      assert [gap] = Recommendation.gaps(result, standard, nil)
      assert gap["next_step"] =~ "mix plumbline.mutate price"

      explicit = Config.standard!("project", [:jido, {:mutation, targets: ["price"]}])
      selection = Config.focus!(explicit, "mutation")

      required =
        Project.assess(
          standard: selection,
          command: fn _, _, _ -> flunk("unexpected command") end
        )

      refute Assessment.passed?(required)
      assert [%{required: true, fact: "mutation.survivors"}] = Assessment.climb(required)
    end)
  end
end
