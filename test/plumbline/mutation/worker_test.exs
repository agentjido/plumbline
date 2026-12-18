defmodule Plumbline.Mutation.WorkerTest do
  use ExUnit.Case

  alias Plumbline.Mutation.{Source, Suite, Worker}

  @moduletag :tmp_dir
  @source "lib/price.ex"
  @caller "lib/host.ex"
  @proof "test/band_test.exs"
  @app :plumbline_price_fixture
  @mod PlumblinePriceFixture
  @proof_mod PlumblinePriceFixtureProof
  @id "PlumblinePriceFixtureProof.test price"
  @key "PlumblinePriceFixtureProof:test price"

  # A nested ExUnit.run would reset the current test server. This adapter
  # executes a compiled fixture and uses the real collector in this VM.
  defmodule Unit do
    alias Plumbline.Mutation.Collector

    def start(autorun: false, formatters: []), do: :ok

    def configure(plumbline_sink: sink), do: Process.put(:sink, sink)

    def configure(opts) do
      [Collector] = opts[:formatters]
      0 = opts[:seed]
      100 = opts[:timeout]
      :infinity = opts[:max_failures]
      true = MapSet.member?(opts[:only_test_ids], {PlumblinePriceFixtureProof, :"test price"})
    end

    def run([mod]) do
      test = hd(mod.__ex_unit__().tests)
      passed = mod.value() == true
      state = if passed, do: nil, else: {:failed, [{:error, :bad, []}]}
      {:ok, empty} = Collector.init(plumbline_sink: Process.get(:sink))
      {:noreply, full} = Collector.handle_cast({:test_finished, %{test | state: state}}, empty)
      Collector.handle_cast({:suite_finished, %{}}, full)
      %{total: 1, failures: if(passed, do: 0, else: 1)}
    end
  end

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    File.mkdir_p!("lib")
    File.mkdir_p!("test")
    File.mkdir_p!("ebin")

    File.write!("mix.exs", """
    defmodule PlumblinePriceBuild.MixProject do
      use Mix.Project
      def project, do: [app: :plumbline_price_fixture, version: "0.1.0"]
    end
    """)

    File.write!("test/test_helper.exs", "# Offline fixture\n")
    build = Path.expand("ebin")
    Code.prepend_path(build)

    on_exit(fn ->
      Application.unload(@app)
      Code.delete_path(build)

      for mod <- [@mod, PlumblinePriceHost, @proof_mod] do
        :code.purge(mod)
        :code.delete(mod)
        :code.purge(mod)
      end

      File.cd!(previous)
    end)

    :ok
  end

  defp fixture(definition, value, callers \\ []) do
    File.write!(@source, "defmodule PlumblinePriceFixture do\n#{definition}\nend\n")

    File.write!(@proof, """
    defmodule PlumblinePriceFixtureProof do
      def __ex_unit__ do
        test = %ExUnit.Test{name: :"test price", module: __MODULE__,
          tags: %{file: __ENV__.file, line: 3, obligation: "price.I1"}}
        %{tests: [test]}
      end
      def value, do: #{value}
    end
    """)

    modules =
      for file <- [@source | callers], {mod, bytes} <- Code.compile_file(file) do
        File.write!("ebin/#{mod}.beam", bytes)
        mod
      end

    :ok = :application.load({:application, @app, [vsn: ~c"0.1", modules: modules]})

    %{
      "component" => "price.I1",
      "modules" => [inspect(@mod)],
      "ids" => ["price.I1"],
      "only" => [],
      "seed" => 0,
      "timeout_ms" => 100,
      "limited" => false,
      "tests" => %{@id => %{"file" => @proof, "line" => 3, "obligations" => ["price.I1"]}},
      "macros" => callers != [],
      "callers" => callers,
      "reviews" => "price.survivors.json"
    }
  end

  defp loaded(module) do
    assert {:module, ^module} = Code.ensure_loaded(module)
    module
  end

  test "the worker restores the actual original BEAM and leaves every source untouched" do
    group = fixture("def value, do: true", "PlumblinePriceFixture.value()")
    files = Plumbline.Digest.files([@source, @proof, "mix.exs"])
    File.write!("request", JSON.encode!(group))
    original = System.get_env("PLUMBLINE_WORKER")

    on_exit(fn ->
      if original,
        do: System.put_env("PLUMBLINE_WORKER", original),
        else: System.delete_env("PLUMBLINE_WORKER")
    end)

    System.put_env("PLUMBLINE_WORKER", File.cwd!())

    Mix.Project.in_project(@app, ".", fn _ ->
      assert Worker.main(Unit) == :ok
      report = "result" |> File.read!() |> JSON.decode!()
      assert report["verified_original"]
      assert report["summary"]["killed"] == 2
      assert report["summary"]["score"] == 1.0
      assert report["tests"][@key]["unique_mutants"] == ["m001", "m002"]
      assert report["obligations"]["price.I1"]["killed"] == 2
      assert loaded(@mod).value()
      assert [{_, _, _}] = elem(Source.prepare!(%{group | "only" => ["m001"]}), 0).originals

      assert_raise Mix.Error, ~r/Unknown mutation IDs/, fn ->
        Source.prepare!(%{group | "only" => ["m999"]})
      end
    end)

    assert files == Plumbline.Digest.files([@source, @proof, "mix.exs"])
    refute System.get_env("PLUMBLINE_WORKER")
  end

  test "macro mode rebuilds callers and restores tests against the baseline" do
    File.write!(@caller, """
    defmodule PlumblinePriceHost do
      require PlumblinePriceFixture
      def enabled, do: PlumblinePriceFixture.enabled()
    end
    """)

    group =
      fixture("defmacro enabled, do: quote(do: true)", "PlumblinePriceHost.enabled()", [@caller])

    Mix.Project.in_project(@app, ".", fn _ ->
      report = Worker.run!(group, Unit)

      assert [
               %{"operator" => "return_nil", "verdict" => "killed"},
               %{"operator" => "boolean_flip", "verdict" => "killed"}
             ] = report["mutants"]

      assert loaded(PlumblinePriceHost).enabled()

      assert_raise Mix.Error, ~r/No changes/, fn ->
        Source.prepare!(%{group | "macros" => false})
      end

      assert_raise Mix.Error, ~r/distinct/, fn ->
        Source.prepare!(%{group | "callers" => [@source]})
      end

      assert_raise Mix.Error, ~r/distinct/, fn ->
        Source.prepare!(%{group | "callers" => [@caller, @caller]})
      end

      File.ln_s!("price.ex", "lib/alias.ex")
      assert_raise Mix.Error, fn -> Source.prepare!(%{group | "callers" => ["lib/alias.ex"]}) end
    end)
  end

  test "compilation errors are invalid and the original still works" do
    group =
      fixture("def value, do: &String.trim/1", "is_function(PlumblinePriceFixture.value(), 1)")

    Mix.Project.in_project(@app, ".", fn _ ->
      report = Worker.run!(group, Unit)
      assert report["summary"]["invalid"] == 1
      assert report["summary"]["killed"] == 3

      assert [%{"operator" => "arithmetic_swap", "from" => "/", "to" => "*"}] =
               Enum.filter(report["mutants"], &(&1["verdict"] == "invalid"))

      assert loaded(@mod).value().("  demo ") == "demo"
    end)
  end

  test "only modules from this build and safe local caller paths are allowed" do
    group = fixture("def value, do: false", "true")

    Mix.Project.in_project(@app, ".", fn _ ->
      for file <- ["../outside.ex", Path.expand(@source), "missing.ex", @proof] do
        assert_raise Mix.Error, ~r/local .ex/, fn ->
          Source.prepare!(%{group | "callers" => [file]})
        end
      end

      assert_raise Mix.Error, ~r/project module/, fn ->
        Source.prepare!(%{group | "modules" => ["String"]})
      end

      File.write!("other.ex", "raise \"outside the build\"")

      assert_raise Mix.Error, ~r/compiled project caller/, fn ->
        Source.prepare!(%{group | "callers" => ["other.ex"]})
      end

      File.write!(@source, "bad(")
      assert_raise Mix.Error, ~r/price.ex/, fn -> Source.prepare!(group) end
      File.write!(@source, "defmodule PlumblinePriceFixture do\n def value, do: nope(1)\nend\n")
      assert_raise Mix.Error, ~r/must compile/, fn -> Source.prepare!(group) end
    end)
  end

  test "a failed baseline, missing selected test or changed proof aborts the run" do
    group = fixture("def value, do: false", "PlumblinePriceFixture.value()")
    context = Suite.open!(group, Unit)
    assert_raise Mix.Error, ~r/original failed/, fn -> Suite.verify!(context) end
    assert_raise Mix.Error, ~r/not find/, fn -> Suite.open!(%{group | "tests" => %{}}, Unit) end

    assert_raise Mix.Error, ~r/inconsistent/, fn ->
      Suite.validate!(context, [], %{total: 0, failures: 0})
    end

    data = %{
      "file" => @proof,
      "line" => 4,
      "obligations" => ["price.I1"],
      "module" => inspect(@proof_mod),
      "name" => "test price"
    }

    assert_raise Mix.Error, ~r/identity/, fn ->
      Suite.validate!(context, [{@key, data, :passed}], %{total: 1, failures: 0})
    end

    File.write!(@proof, "")
    assert_raise Mix.Error, ~r/modules changed/, fn -> Suite.reload!(context) end
  end
end
