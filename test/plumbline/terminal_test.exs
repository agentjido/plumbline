defmodule Plumbline.TerminalTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Plumbline.Terminal
  alias Plumbline.Terminal.Diagnostics
  alias Plumbline.Terminal.Spinner

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    File.touch!(Path.join(dir, ".formatter.exs"))
    File.touch!(Path.join(dir, "mix.lock"))
    :ok
  end

  test "prints one line per level and combines both contracts without storing the logs", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", "[api: true, obligations: true]")
      output = capture_io(fn -> Terminal.run(&passing/3) end)

      assert output =~ ~r/✓ Build +No warnings or cycles/
      assert output =~ ~r/✓ Readable +No Credo findings/
      assert output =~ ~r/✓ Tested +210 passed · 96.45% coverage/
      assert output =~ ~r/✓ Documented +100% docs and specs/
      assert output =~ ~r/✓ Type checked +No Dialyzer errors/
      assert output =~ ~r/✓ Contracts +3 API tests · 5 passing proofs · 3 obligations/
      refute output =~ "9 behavior cases"
      assert output =~ "PASS  11/11 checks"
      assert length(String.split(output, "\n", trim: true)) == 7
      refute output =~ "raw log"
      refute output =~ "\e"
      refute File.read!("cover/plumbline-run.json") =~ "raw log"
      assert Plumbline.Runner.report().measured == :type_checked
    end)
  end

  test "refreshes one status line and clears it before returning or raising" do
    output =
      capture_io(fn ->
        assert :done = Spinner.run(80, "Tested", "Running tests", fn -> :done end)

        assert_raise RuntimeError, "stop", fn ->
          Spinner.run(32, "Build", "Checking dependencies", fn -> raise "stop" end)
        end

        IO.puts("finished")
      end)

    assert output =~ ~r/⠋ Tested +Running tests · 0s/
    assert output =~ "⠋ Build"
    assert output =~ "\r\e[2Kfinished\n"
    refute output =~ "Checking dependencies"
  end

  test "reports the source location for both Credo formats, then the remaining checks", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      output =
        capture_io(fn ->
          Terminal.run(fn
            "mix", ["credo", "--strict", "--format", "json"], _ ->
              {"Checking 5 files...\n┃ [W] ↗ Remove debug code.\n┃       lib/a.ex:5:3 #(A)\nPlease report incorrect results: ...",
               16}

            "mix", ["credo" | _], _ ->
              {"[R] → lib/b.ex:8:2 Simplify expression.\n", 4}

            exe, args, opts ->
              passing(exe, args, opts)
          end)
        end)

      assert output =~ ~r/✗ Readable +2 Credo findings/
      assert output =~ "✓ Type checked"
      assert output =~ "FAIL  7/9 checks"
      assert output =~ "lib/a.ex:5:3  Remove debug code."
      assert output =~ "lib/b.ex:8:2  Simplify expression."
      refute output =~ "Please report"
    end)
  end

  test "distinguishes advisory findings from a required failure", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/plumbline")
      File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough build\n")

      output =
        capture_io(fn ->
          Terminal.run(fn
            "mix", ["dialyzer" | _], _ -> {"lib/sample.ex:5: Unreachable code\n", 2}
            exe, args, opts -> passing(exe, args, opts)
          end)
        end)

      assert output =~ ~r/! Type checked +dialyzer/
      assert output =~ "PASS  8/9 checks · 1 advisory"
      assert output =~ "lib/sample.ex:5"
    end)
  end

  test "explains a lock failure when every command exits zero", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/plumbline")
      File.write!("test/plumbline/standard.lock", "plumbline 1\nthrough tested\ncoverage 99\n")
      output = capture_io(fn -> Terminal.run(&passing/3) end)
      assert output =~ "FAIL"
      assert output =~ "standard.lock"
      assert output =~ "Raise coverage from 96.45% to at least 99%."
      refute output =~ "✓ Tested"
    end)
  end

  test "keeps decoder messages and limits child output to the failing part" do
    failure = %{exit_code: 1, id: "links", findings: []}
    issue = %{"file" => "doc.md", "line" => 4, "message" => "Broken link"}
    assert Diagnostics.lines(%{failure | findings: [issue]}, "raw") == ["doc.md:4  Broken link"]
    assert [hint] = Diagnostics.lines(failure, "")
    assert hint =~ "links exited with status 1"

    log = "Compiling...\n  1) test a missing link\n" <> String.duplicate("trace\n", 11)
    lines = Diagnostics.lines(failure, log)
    assert length(lines) == 9
    assert hd(lines) =~ "test a missing link"
    assert List.last(lines) =~ "--verbose"
    assert Diagnostics.clean("\e[31mred\e[0m\r\n") == "red\n"
  end

  test "supports single contracts, standalone steps and partial projects", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("test/plumbline/api")
      File.write!("test/plumbline/api/module_test.exs", "use Plumbline.APICase")
      File.write!(".plumbline.exs", "[examples: true, doctor: false, compile: false]")

      output =
        capture_io(fn ->
          Terminal.run(fn
            "mix", ["plumbline.api.check" | _], _ -> {"API contracts passed: 1", 0}
            "mix", ["plumbline.coverage" | _], _ -> {"| 99.5% | Total |", 0}
            exe, args, opts -> passing(exe, args, opts)
          end)
        end)

      assert output =~ ~r/✓ Contracts +1 API test\n/
      assert output =~ ~r/✓ examples +Passed/
      assert output =~ "99.5% coverage"
      assert output =~ "Enable compile"
      refute output =~ "No warnings"
      refute output =~ "100% docs"
    end)
  end

  defp passing("mix", ["plumbline.coverage" | _], _),
    do: {"Result: 210 passed, 3 excluded\n| 96.45% | Total |\n", 0}

  defp passing("mix", ["plumbline.step", "api" | _], _), do: {"api pass · 3 tests\n", 0}

  defp passing("mix", ["plumbline.step", "obligations" | _], _),
    do: {"obligations pass · 9 tests · 5 passing proofs · 3 obligations\n", 0}

  defp passing("mix", _, _), do: {"raw log\n", 0}
end
