defmodule Plumbline.Mutation.ReportsTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Challenge
  alias Plumbline.Mutation
  alias Plumbline.Mutation.{Matrix, Mutant, Reports}

  @moduletag :tmp_dir
  @path "cover/plumbline/challenges/sample.I1.json"
  @test_path "test/plumbline/behavior/sample_test.exs"
  @row %{
    "id" => "SampleTest.test price",
    "name" => "test price",
    "file" => @test_path,
    "status" => "pass",
    "line" => 3,
    "obligation" => "sample.I1"
  }
  @test_data %{
    "file" => @test_path,
    "line" => 3,
    "obligations" => ["sample.I1"],
    "module" => "SampleTest",
    "name" => "test price"
  }

  setup %{tmp_dir: dir} do
    root = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(root) end)
    File.mkdir_p!("test/plumbline/behavior")

    File.write!("test/plumbline/standard.exs", """
    [%Plumbline.Standard.Requirement{id: "sample.I1", must: "Return a price.", boundary: "Price.of/1"}]
    """)

    File.touch!(@test_path)
    :ok
  end

  defp fake(reply) do
    fn
      "mix",
      ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All", @test_path],
      opts ->
        assert {"MIX_ENV", "test"} in opts[:env]
        {"PLUMBLINE_TEST " <> JSON.encode!(@row) <> "\nPLUMBLINE_SUITE 1\n", 0}

      "mix",
      ["run", "--no-compile", "--no-deps-check", "-e", "Plumbline.Mutation.Worker.main()"],
      opts ->
        env = Map.new(opts[:env])
        assert env["MIX_ENV"] == "test"
        dir = env["PLUMBLINE_WORKER"]
        send(self(), {:private_dir, dir})
        group = Path.join(dir, "request") |> File.read!() |> JSON.decode!()
        {body, code} = reply.(group)
        if body, do: File.write!(Path.join(dir, "result"), JSON.encode!(body))
        {"test log", code}
    end
  end

  defp result(group) do
    m = %Mutant{
      id: "m001",
      file: "lib/price.ex",
      module: "Price",
      index: 1,
      line: 7,
      column: 5,
      operator: :integer_shift,
      from: "1",
      to: "2",
      verdict: :survived
    }

    Matrix.build(group, [m], %{"SampleTest:test price" => @test_data}, [m.file], 2)
  end

  test "climb ignores saved Covenant matrices without a verified revision" do
    before = Plumbline.Report.preview(Plumbline.Runner.report())
    path = "tmp/covenant/mutate/sample.I1/kill_matrix.json"
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, JSON.encode!(%{component: "sample.I1", fail_fast: true}))
    assert Plumbline.Report.preview(Plumbline.Runner.report()) == before
  end

  test "a complete run feeds climb without replacing the CI assessment" do
    before = Plumbline.Runner.report()
    refute Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Mutation challenges"
    command = fake(fn group -> {result(group), 0} end)

    output =
      capture_io(fn ->
        assert [%{"summary" => %{"survived" => 1}}] = Mutation.run([], [], command)
      end)

    assert output =~ @path
    assert_receive {:private_dir, dir}
    refute File.exists?(dir)
    assert Plumbline.Runner.report() == before
    text = Plumbline.Report.preview(Plumbline.Runner.report())
    assert text =~ "Mutation challenges"
    assert text =~ "sample.I1"
    assert text =~ "lib/price.ex:7:5"
    assert length(String.split(text, "lib/price.ex:7:5")) == 2
    assert text =~ "1 to review"
    assert text =~ "0 killed, 1 survived"
    assert text =~ "m001"
    assert text =~ "No kills credited"

    full = File.read!(@path)
    output = capture_io(fn -> Mutation.run(["sample.I1"], [only: "m001"], command) end)
    assert output =~ "Focused"
    refute output =~ "No kills credited"
    assert File.read!(@path) == full
    assert File.regular?("cover/plumbline/challenges/focused/sample.I1.json")
    File.write!(@test_path, "# changed\n")
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Stale or invalid"
    refute Plumbline.Report.preview(Plumbline.Runner.report()) =~ "0 killed"
    File.write!(@test_path, "")
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "0 killed"
    File.write!(@path, String.replace(full, "survived", "killed"))
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Stale or invalid"
    File.write!(@path, "{")
    assert Plumbline.Report.preview(Plumbline.Runner.report()) =~ "Stale or invalid"
    File.write!("cover/plumbline/challenges/another.json", "{")

    assert length(
             String.split(Plumbline.Report.preview(Plumbline.Runner.report()), "Stale or invalid")
           ) == 2
  end

  test "empty, inconsistent, failed and changed-input runs cannot publish evidence" do
    for reply <- [
          fn _ -> {nil, 0} end,
          fn _ -> {nil, 4} end,
          fn _ -> {%{"component" => "sample.I1", "verified_original" => true}, 0} end,
          fn group -> {Map.put(result(group), "verified_original", false), 0} end,
          fn group -> {Map.put(result(group), "component", "other"), 0} end,
          fn group -> {put_in(result(group), ["summary", "mutants"], 2), 0} end,
          fn group -> {put_in(result(group), ["baseline", "tests"], 2), 0} end,
          fn group ->
            {put_in(result(group), ["tests", "SampleTest:test price", "line"], 9), 0}
          end,
          fn group -> {Map.put(result(group), "tests", %{"other" => %{}}), 0} end,
          fn group -> {Map.put(result(group), "problems", []), 0} end,
          fn group -> {put_in(result(group), ["summary", "annotated"], 1), 0} end,
          fn group -> {put_in(result(group), ["survivors", Access.at(0), "id"], "m999"), 0} end,
          fn group ->
            {put_in(result(group), ["mutants", Access.at(0), "verdict"], "killed"), 0}
          end,
          fn group -> {Map.put(result(group), "selection", %{}), 0} end,
          fn group ->
            File.write!(@test_path, "new input")
            {result(group), 0}
          end
        ] do
      capture_io(fn -> assert_raise Mix.Error, fn -> Mutation.run([], [], fake(reply)) end end)
      assert_receive {:private_dir, dir}
      refute File.exists?(dir)
      refute File.exists?(@path)
    end
  end

  test "a focused report includes a path and never supplies full credit" do
    capture_io(fn ->
      assert_raise Mix.Error, ~r/Incomplete result/, fn ->
        Mutation.run(["sample.I1"], [only: "m002"], fake(fn g -> {result(g), 0} end))
      end

      assert [report] =
               Mutation.run(["sample.I1"], [module: "Price"], fake(fn g -> {result(g), 0} end))

      assert report["selection"]["modules"] == ["Price"]
      assert Reports.describe(%{report | "problems" => []}, "demo") =~ "Focused"
      assert Reports.preview(fn -> "rev" end) == ""
    end)
  end

  test "the CLI rejects invalid options and reports unresolved decisions" do
    for args <- [
          ~w(--timeout 0),
          ~w(--seed -1),
          ~w(--timeout slow),
          ~w(--unknown),
          ~w(--caller lib/user.ex)
        ] do
      assert_raise Mix.Error, fn -> Challenge.run(args) end
    end

    args =
      ~w(sample.I1 --macros --caller lib/user.ex --module Price --only m001 --seed 8 --timeout 250)

    assert :ok =
             Challenge.execute(args, fn ["sample.I1"], opts ->
               assert Keyword.get_values(opts, :caller) == ["lib/user.ex"]
               assert opts[:module] == "Price"
               assert opts[:seed] == 8
               assert opts[:timeout] == 250
               assert opts[:only] == "m001"
               [%{"problems" => []}]
             end)

    assert_raise Mix.Error, ~r/Review 2/, fn ->
      Challenge.execute([], fn [], [] -> [%{"problems" => ["first", "second"]}] end)
    end

    assert_raise Mix.Error, ~r/focused report/, fn ->
      Challenge.execute(~w(sample.I1 --only m001), fn _, _ -> [%{"problems" => ["one"]}] end)
    end
  end
end
