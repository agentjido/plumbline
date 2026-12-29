defmodule Plumbline.SpecClimbTest do
  use ExUnit.Case
  alias Mix.Tasks.Plumbline.{Llm, Mutate}
  alias Plumbline.Plugins.LLM.{Climb, Inputs, Specs, Verification}
  @moduletag :tmp_dir
  @moduletag timeout: 180_000

  setup {Plumbline.TestProject, :setup}

  test "a writer list never falls back to the whole project on invalid input", ctx do
    File.cd!(ctx.app, fn ->
      path = "test/plumbline/specs/number.json"
      File.mkdir_p!("test/support")
      File.write!("test/support/helper.ex", "# helper")

      for data <- [
            %{unknown: []},
            %{writer: nil},
            %{writer: []},
            %{writer: ["lib/missing.ex"]},
            %{writer: ["lib/tiny.ex", "lib/tiny.ex"]},
            %{writer: ["test/support/helper.ex"]},
            %{writer: ["lib/tiny.ex", "mix.exs"]},
            %{writer: ["lib/../lib/tiny.ex"]},
            %{verify: [".."]},
            %{verify: ["deps"]},
            %{verify: ["/tmp"]},
            %{verify: [".git"]},
            %{local_providers: [true]}
          ] do
        File.write!(path, JSON.encode!(data))
        assert_raise ArgumentError, fn -> Inputs.project!("number") end
      end

      File.write!(path, JSON.encode!(%{writer: ["lib/tiny.ex", "test/support/helper.ex"]}))
      {_, spec, _} = Inputs.project!("number")
      refute Inputs.editable?(spec.policy, "test/support/helper.ex")
      refute Inputs.editable?(spec.policy, "lib/other.ex")
      assert Inputs.editable?(spec.policy, "lib/tiny.ex")

      File.write!(path, JSON.encode!(%{verify: ["checks"]}))
      assert_raise File.Error, fn -> Inputs.project!("number") end
      File.ln_s!("..", "checks")
      assert_raise ArgumentError, ~r/Unsafe path/, fn -> Inputs.project!("number") end
    end)
  end

  test "a malformed or stale counterexample cannot edit the project", ctx do
    File.cd!(ctx.app, fn ->
      base = %{scenario: "One", file: "lib/tiny.ex", before: "do: 0", after: "do: 1"}
      original = File.read!(base.file)

      for edit <- [
            %{},
            Map.put(base, :extra, true),
            %{base | file: "test/keep_test.exs"},
            %{base | scenario: "Other"},
            %{base | before: "absent"},
            %{base | before: "do"},
            %{base | after: base.before}
          ] do
        File.write!("case.json", JSON.encode!(edit))
        assert_raise Mix.Error, fn -> Mutate.run(~w(--spec number --counterexample case.json)) end
      end

      assert_raise Mix.Error, fn ->
        Mutate.run(~w(--spec number --counterexample case.json --list))
      end

      assert File.read!(base.file) == original
    end)
  end

  test "a named proof and a numbered proof cannot claim the same scenario", ctx do
    File.cd!(ctx.app, fn ->
      standard = Plumbline.Config.load!()
      dir = "test/plumbline/contracts/number"
      named = dir <> "/scenario_one_test.exs"
      File.cp!(dir <> "/01.exs", named)

      assert_raise ArgumentError, ~r/Expected one reviewed file/, fn ->
        Specs.load!("number", standard)
      end

      File.rm!(dir <> "/01.exs")

      assert [%{file: ^named, active: ^named}] =
               Specs.load!("number", standard).scenarios |> Map.values()
    end)
  end

  test "stale guidance or spec blocks editing", ctx do
    File.cd!(ctx.app, fn ->
      standard = Plumbline.Config.load!()
      spec = Specs.load!("number", standard)
      File.write!("guidance/dependencies.md", "changed")

      assert_raise ArgumentError, ~r/Stale guidance/, fn ->
        Specs.prompt(spec, %{gaps: Map.keys(spec.scenarios)}, [])
      end

      File.write!("test/plumbline/specs/number.md", "changed")
      assert_raise ArgumentError, ~r/stale spec/, fn -> Specs.load!("number", standard) end
    end)
  end

  test "an unrelated test cannot satisfy an inactive proof", ctx do
    File.cd!(ctx.app, fn ->
      spec = Specs.load!("number", Plumbline.Config.load!())
      [{id, item}] = Map.to_list(spec.scenarios)
      row = %{"file" => item.active, "outcome" => "passed", "tags" => item.selection.tags}
      report = %{met: [id], cases: [row]}
      assert ^report = Verification.reviewed!(report, spec.scenarios)

      for cases <- [
            [],
            [row, row],
            [%{row | "file" => "test/elsewhere.exs"}],
            [row, %{row | "tags" => %{}, "outcome" => "skipped"}]
          ] do
        assert_raise ArgumentError, ~r/reviewed proof/, fn ->
          Verification.reviewed!(%{report | cases: cases}, spec.scenarios)
        end
      end
    end)
  end

  defp set_env(key, value) do
    old = System.get_env(key)
    on_exit(fn -> if old, do: System.put_env(key, old), else: System.delete_env(key) end)
    System.put_env(key, value)
  end

  defmodule CustomCheck do
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: Plumbline.Check.new!(:required, "custom", equals: true)
    @impl true
    def observe(_, _), do: raise("preview must never run a custom provider")
  end

  test "a focused preview can verify behavior without approving unassessed checks", ctx do
    set_env("ERL_LIBS", ctx.lib)

    File.cd!(ctx.app, fn ->
      File.write!(".plumbline.exs", "[:test, :behavior, #{inspect(CustomCheck)}]")
      File.write!("lib/tiny.ex", "defmodule Tiny do\n  def value, do: 1\nend\n")

      File.rename!(
        "test/plumbline/contracts/number/01.exs",
        "test/plumbline/contracts/number/01_test.exs"
      )

      output = ExUnit.CaptureIO.capture_io(fn -> Llm.run(~w(--climb --spec number --agent)) end)

      assert %{
               "scope_passed" => true,
               "project_passed" => nil,
               "passed" => false,
               "unassessed" => ["project.custom"],
               "harness_starts" => 0
             } = JSON.decode!(output)

      assert_raise ArgumentError, ~r/only local built-in checks/, fn ->
        Climb.run([spec: "number", live: "../unsafe"], fn _, _ -> flunk("writer started") end)
      end

      refute File.exists?("../unsafe")
    end)
  end

  test "human preview does not need a writer or Codex", ctx do
    set_env("ERL_LIBS", ctx.lib)

    File.cd!(ctx.app, fn ->
      preview = ExUnit.CaptureIO.capture_io(fn -> Llm.run(~w(--climb --spec number)) end)
      assert preview =~ "preview · scope_passed false"
      assert preview =~ "Harness starts 0"
      assert preview =~ "drift · One"
      assert preview =~ "codex"
      assert preview =~ "lib/tiny.ex"

      for path <- [ctx.app, "inside", " "] do
        assert_raise Mix.Error, ~r/new directory/, fn ->
          Llm.run(["--live", path | ~w(--climb --spec number)])
        end
      end
    end)
  end

  if :os.type() == {:unix, :darwin} do
    @support Path.expand("../support/spec_climb", __DIR__)

    test "invalid Codex paths fail before writing a run directory", ctx do
      set_env("CODEX_BIN", "relative-codex")

      File.cd!(ctx.app, fn ->
        assert_raise Mix.Error, ~r/CODEX_BIN/, fn ->
          Llm.run(~w(--climb --spec number --provider codex --live ../bad-exe))
        end

        refute File.exists?("../bad-exe")
      end)
    end

    test "Codex retries a compile failure in the sandbox and reruns without calls", ctx do
      set_env("CODEX_BIN", @support <> "/codex")
      set_env("CLIMB_SECRET", "should never reach the writer")
      args = ~w(--climb --spec number --agent --provider codex --limit 2)

      run = fn app, folder ->
        File.cd!(app, fn ->
          ExUnit.CaptureIO.capture_io(fn ->
            Llm.run(["--live", Path.join(ctx.tmp_dir, folder) | args])
          end)
          |> JSON.decode!()
        end)
      end

      report = run.(ctx.app, "codex")
      assert report["scope_passed"]
      assert report["harness_starts"] == 2
      assert [bad, good] = report["history"]
      assert bad["decision"] == "rejected"
      assert good["decision"] == "accepted"
      assert good["process"]["usage"]["output_tokens"] == 45
      assert bad["from"] == good["from"]
      assert File.read!(ctx.app <> "/lib/tiny.ex") =~ "do: 0"
      assert File.read!(report["workspace"] <> "/lib/tiny.ex") =~ "do: 1"
      refute File.exists?(ctx.tmp_dir <> "/codex/candidate")

      again = run.(report["workspace"], "again")
      assert again["accepted_tree"] == report["accepted_tree"]
      assert again["harness_starts"] == 0
      assert again["scope_passed"]
    end
  end
end
