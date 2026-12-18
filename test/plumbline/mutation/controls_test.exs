defmodule Plumbline.Mutation.ControlsTest do
  use ExUnit.Case

  alias Plumbline.Mutation.{Collector, Controls, Suite, Worker}

  @moduletag :tmp_dir
  @app :control_fixture
  @proof "test/proof_test.exs"
  @other "test/other_test.exs"
  @extra "test/extra_test.exs"

  # Keep ExUnit's own runner active. The worker uses a compiled fixture in this VM.
  defmodule Unit do
    def start(_opts), do: :ok
    def configure(plumbline_sink: sink), do: Process.put(:sink, sink)
    def configure(opts), do: send(Plumbline.Mutation.ControlsTest, opts[:only_test_ids])

    def run(modules) do
      {pid, ref} = Process.get(:sink)

      entries =
        for mod <- modules, test <- mod.__ex_unit__().tests do
          {key, data, _} = Collector.entry(test)
          {key, data, mod.outcome(test.name)}
        end

      send(pid, {ref, entries})
      %{total: length(entries), failures: Enum.count(entries, &(elem(&1, 2) != :passed))}
    end
  end

  test "only survivors reach the controls and detections stay outside the proof score", ctx do
    previous = File.cwd!()
    File.cd!(ctx.tmp_dir)
    File.mkdir_p!("ebin")
    File.mkdir_p!("test")
    build = Path.expand("ebin")
    Code.prepend_path(build)
    Process.register(self(), __MODULE__)

    on_exit(fn ->
      Application.unload(@app)
      Code.delete_path(build)

      for mod <- [ControlFixture, ControlProof, ControlOther, ControlExtra] do
        :code.purge(mod)
        :code.delete(mod)
        :code.purge(mod)
      end

      File.cd!(previous)
    end)

    group = project()
    report = Mix.Project.in_project(@app, ".", fn _ -> Worker.run!(group, Unit) end)
    assert_received %MapSet{}
    assert_received nil
    assert report["summary"]["killed"] == 1
    assert report["summary"]["timeouts"] == 1
    assert report["summary"]["survived"] == 2
    assert report["obligations"]["price.I1"]["killed"] == 1
    assert Map.keys(report["tests"]) == ["ControlProof:test price"]
    assert report["reach"]["ControlFixture.price/0"] == "called"
    assert report["reach"]["ControlFixture.other/0"] == "uncalled"
    controls = report["controls"]
    assert controls["files"] == [@extra, @other]
    assert map_size(controls["tests"]) == 3
    assert controls["tests"]["ControlOther:test value"]["obligations"] == ["other.I1"]
    ids = for %{"id" => id, "verdict" => "survived"} <- report["mutants"], do: id
    assert Enum.sort(Map.keys(controls["results"])) == ids

    for id <- ids do
      assert controls["results"][id] == %{
               "failed" => ["ControlOther:test value"],
               "inconclusive" => ["ControlExtra:test setup", "ControlExtra:test slow"]
             }
    end

    assert Code.ensure_loaded!(ControlFixture).other()

    assert_raise Mix.Error, ~r/already a selected proof/, fn ->
      Controls.inventory!([ControlProof], [@proof], group["tests"])
    end
  end

  test "a changed, excluded or missing control cannot produce a result" do
    data = %{"file" => @other, "line" => 4}
    suite = %{ids: :controls, tests: %{"test" => data}}
    result = %{total: 1, failures: 0}

    assert_raise Mix.Error, ~r/identity/, fn ->
      Suite.validate!(suite, [{"test", %{data | "line" => 5}, :passed}], result)
    end

    for entries <- [[], [{"test", data, :incomplete}]] do
      assert_raise Mix.Error, ~r/inconsistent/, fn -> Suite.validate!(suite, entries, result) end
    end

    assert_raise Mix.Error, ~r/distinct/, fn -> Controls.inventory!([], [@other], %{}) end

    assert_raise Mix.Error, ~r/compile m007/, fn ->
      Controls.verdict!("m007", {:error, "invalid"})
    end
  end

  defp project do
    File.write!("mix.exs", """
    defmodule ControlFixture.MixProject do
      use Mix.Project
      def project, do: [app: :control_fixture, version: "0.1.0"]
    end
    """)

    File.write!("control.ex", """
    defmodule ControlFixture do
      def price, do: true
      def other, do: true
    end
    """)

    [{mod, beam}] = Code.compile_file("control.ex")
    File.write!("ebin/#{mod}.beam", beam)
    :ok = :application.load({:application, @app, [vsn: ~c"0.1", modules: [mod]]})

    fixture(@proof, ControlProof, "price.I1", ["price"], """
    def outcome(_), do: %{true => :passed, false => :timeout, nil => :failed}[ControlFixture.price()]
    """)

    fixture(@other, ControlOther, "other.I1", ["value"], """
    def outcome(_), do: if(ControlFixture.other(), do: :passed, else: :failed)
    """)

    fixture(@extra, ControlExtra, nil, ["slow", "setup"], """
    def outcome(name) do
      if ControlFixture.other(), do: :passed, else: if(name == :"test slow", do: :timeout, else: :invalid)
    end
    """)

    proof = %{"file" => @proof, "line" => 3, "obligations" => ["price.I1"]}

    %{
      "component" => "price.I1",
      "modules" => [inspect(mod)],
      "ids" => ["price.I1"],
      "tests" => %{"ControlProof.test price" => proof},
      "controls" => [@other, @extra],
      "only" => [],
      "seed" => 0,
      "timeout_ms" => 100,
      "macros" => false,
      "callers" => [],
      "limited" => false,
      "reviews" => "price.survivors.json"
    }
  end

  defp fixture(file, mod, id, names, code) do
    File.write!(file, """
    defmodule #{inspect(mod)} do
      def __ex_unit__ do
        tags = %{file: __ENV__.file, line: 3, obligation: #{inspect(id)}}
        tests = for name <- #{inspect(names)}, do:
          %ExUnit.Test{module: __MODULE__, name: String.to_atom("test " <> name), tags: tags}
        %{tests: tests}
      end
      #{code}
    end
    """)
  end
end
