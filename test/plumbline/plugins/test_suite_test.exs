defmodule Plumbline.Plugins.TestSuiteTest do
  use ExUnit.Case, async: true

  alias Plumbline.Contract.{Context, Execution, Spec}
  alias Plumbline.Plugins.TestSuite

  @a "test/a_test.exs"
  @b "test/some/b_test.exs"
  @minimum %{@b => 1, @a => 2}

  @tag scenario: "plan"
  test "plan the same files and minimums with a fixed seed, test environment and optional tags" do
    {:ok, spec} = plan(include: ["replay"], env: [{"MODE", "offline"}])

    assert [
             "test",
             "--seed",
             "0",
             "--formatter",
             "Plumbline.TestEvents.All",
             "--include",
             "replay",
             @a,
             @b
           ] = spec.args

    assert spec.env == [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}, {"MODE", "offline"}]
    assert spec.settings == %{minimum: @minimum}
    assert spec.output == :capture
    assert Spec.validate!(spec, TestSuite) == spec
  end

  @tag scenario: "invalid"
  test "reject empty or ambiguous plans and paths outside the test tree" do
    for value <- [
          %{},
          [],
          %{@a => 0},
          %{@a => 1.5},
          %{@a => %{}},
          %{@a => %{"" => 1}},
          %{@a => %{" bad" => 2}},
          %{@a => %{"strict" => 0}},
          %{@a => %{strict: 1}},
          %{"other/x_test.exs" => 1},
          %{"test/../x_test.exs" => 1},
          %{"test/*_test.exs" => 1},
          %{"test/a.exs" => 1}
        ] do
      assert {:error, _} = TestSuite.plan(Context.current(), minimum: value)
    end

    for tags <- [["--only"], ["a b"], :replay] do
      assert {:error, _} = plan(include: tags)
    end

    assert_raise ArgumentError, fn -> plan(unknown: true) end
    {:ok, bad} = plan(env: [{"MIX_ENV", "prod"}])
    assert_raise Mix.Error, fn -> Spec.validate!(bad, TestSuite) end
  end

  @tag scenario: "files"
  test "each file has its own floor and extra passing tests are allowed" do
    assert {:ok, %{metrics: %{tests: 4, files: 2}}} = decode([@b, @a, @b, @a])
    assert {:error, message} = decode([@b, @b, @b, @a])
    assert message =~ "#{@a} expected at least 2 passing tests, got 1"
    assert {:error, message} = decode([@a, @a, @a])
    assert message =~ @b
    assert {:error, _} = decode([])
    assert {:error, _} = decode([@a, @a, @b, "test/c_test.exs"])
  end

  @tag scenario: "status"
  test "a passing total cannot mask skipped, excluded or failed cases" do
    for status <- ~w(skip excluded fail unverified) do
      assert {:error, message} = decode([@a, @a, @b, {@b, status}])
      assert message =~ status
      assert message =~ @b
    end
  end

  @tag scenario: "scenarios"
  test "a scenario cannot borrow passes from other cases or files" do
    minimum = %{@a => %{"auto" => 2, "strict" => 1}, @b => 1}
    assert {:ok, spec} = TestSuite.plan(Context.current(), minimum: minimum)

    run = fn third ->
      output =
        [{@a, "auto"}, {@a, "strict"}, {@a, third}, {@b, "auto"}]
        |> Enum.with_index(fn {path, scenario}, index -> row({path, "pass", scenario}, index) end)
        |> Enum.join("\n")

      TestSuite.decode(spec, %Execution{output: output <> "\nPLUMBLINE_SUITE 4", exit_code: 0})
    end

    assert {:ok, %{metrics: %{tests: 4, files: 2, scenarios: 2}}} = run.("auto")
    assert {:error, message} = run.("strict")
    assert message =~ "#{@a} scenario auto expected at least 2 passing tests, got 1"
    assert {:error, _} = run.(nil)
  end

  @tag scenario: "events"
  test "refuse partial streams, duplicate IDs and unexplained exits" do
    assert {:error, "Incomplete ExUnit stream"} = run("plain output", 0)
    assert {:error, "Invalid ExUnit record"} = run("PLUMBLINE_TEST {bad}\nPLUMBLINE_SUITE 1", 0)
    line = row(@a, 1)
    assert {:error, "Duplicate ExUnit case ID"} = run("#{line}\n#{line}\nPLUMBLINE_SUITE 2", 0)
    assert {:error, "mix test exited with code 7"} = decode([@a, @a, @b], 7)

    "PLUMBLINE_TEST " <> json = line

    for {key, value} <- [{"id", ""}, {"id", "  "}, {"name", ""}, {"file", " "}, {"line", -1}] do
      invalid = json |> JSON.decode!() |> Map.put(key, value) |> JSON.encode!()
      output = "#{row(@a, 0)}\nPLUMBLINE_TEST #{invalid}\n#{row(@b, 2)}\nPLUMBLINE_SUITE 3"
      assert {:error, "Invalid ExUnit record"} = run(output, 0)
    end
  end

  defp plan(opts \\ []), do: TestSuite.plan(Context.current(), [minimum: @minimum] ++ opts)

  defp decode(files, code \\ 0) do
    lines = files |> Enum.with_index(&row/2) |> Enum.join("\n")
    run("ordinary output\n#{lines}\nPLUMBLINE_SUITE #{length(files)}\n", code)
  end

  defp row({file, status, scenario}, index) do
    data = %{
      file: file,
      scenario: scenario,
      line: 10,
      name: "test #{index}",
      id: "Example.test #{index}",
      status: status
    }

    "PLUMBLINE_TEST " <> JSON.encode!(data)
  end

  defp row({file, status}, index), do: row({file, status, nil}, index)
  defp row(file, index), do: row({file, "pass"}, index)

  defp run(output, code) do
    {:ok, spec} = plan()
    TestSuite.decode(spec, %Execution{output: output, exit_code: code})
  end
end
