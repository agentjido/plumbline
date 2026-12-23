defmodule Plumbline.Mutation.CompilerTest do
  use ExUnit.Case
  alias Plumbline.Plugins.Mutation.{Compiler, Dependencies, Mutant, Mutator, Target, Workdir}

  @moduletag :tmp_dir
  @file_name "test/plumbline/mutations/sample.exs"

  setup %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, Path.dirname(@file_name)))
    File.write!(Path.join(dir, "test/test_helper.exs"), "")
    File.write!(Path.join(dir, "test/first_test.exs"), "")
    File.write!(Path.join(dir, "test/second_test.exs"), "")

    on_exit(fn ->
      for module <- [CallerExample, CallerProvider, CallerHelper, CallerConsumer] do
        :code.purge(module)
        :code.delete(module)
        :code.purge(module)
      end
    end)
  end

  test "recompile callers of macro output and functions used at compile time", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!("provider.ex", """
      defmodule CallerProvider do
        def basis(x), do: x + 1
      end
      """)

      File.write!("helper.ex", """
      defmodule CallerHelper do
        defmacro total(x), do: quote(do: unquote(x) + 3)
      end
      """)

      File.write!("caller.ex", """
      defmodule CallerExample do
        require CallerHelper
        @basis CallerProvider.basis(1)
        def total, do: CallerHelper.total(@basis)
      end
      """)

      File.write!("consumer.ex", """
      defmodule CallerConsumer do
        @value CallerExample.total()
        def value, do: @value
      end
      """)

      File.write!(@file_name, """
      [source: ["provider.ex", "helper.ex"], exunit: "test/*_test.exs", sites: :auto,
       macros: true, selective_recompile: true, recompile: ["caller.ex", "consumer.ex"],
       operators: [:arithmetic_swap]]
      """)

      plan = Target.load!("sample")
      assert plan.suites == [{"exunit", ~w(test/first_test.exs test/second_test.exs)}]
      [_, {_, ordinary}, {_, macro}] = plan.variants
      assert macro.function == "total/1"
      assert {:ok, %{"dependencies" => graph}} = Compiler.prepare(plan, nil, "exunit", dir)
      consumer = Module.concat(List.last(graph)["modules"])
      assert consumer.value() == 5
      assert [first, second] = graph
      assert "CallerProvider" in first["uses"]
      assert "CallerHelper" in first["uses"]
      assert "CallerExample" in second["uses"]
      plan = Map.put(plan, :dependencies, graph)
      assert Compiler.affected(plan, ordinary) == plan.callers
      assert Compiler.affected(plan, macro) == plan.callers
      assert {:ok, _} = Compiler.prepare(plan, ordinary, "exunit", dir)
      assert consumer.value() == 3
      assert {:ok, _} = Compiler.prepare(plan, macro, "exunit", dir)
      assert consumer.value() == -1

      independent = for entry <- graph, do: Map.put(entry, "uses", ["String"])
      assert Compiler.affected(%{plan | dependencies: independent}, ordinary) == []
      assert Compiler.affected(%{plan | dependencies: independent}, macro) == plan.callers

      File.write!(
        "consumer.ex",
        "defmodule CallerConsumer do\n @v missing()\n def value, do: @v\nend"
      )

      assert {:error, message} = Compiler.prepare(plan, ordinary, "exunit", dir)
      assert message =~ "consumer.ex"
      assert {:ok, :all} == Dependencies.measure(fn -> :ok end, [Dependencies])
      assert :ok == Dependencies.trace(:start, %{})
    end)
  end

  test "module and function scope, protocol identity and quoted modules stay separate", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      File.write!("sample.ex", """
      defmodule Top do
        defmodule Inner do
          def f, do: true
          def g, do: false
        end
        defmacro generate do
          quote do
            defmodule Generated do
              def handle, do: true
            end
          end
        end
      end
      defimpl SampleProtocol, for: [Integer, Float] do
        def handle(_), do: true
      end
      """)

      File.write!(@file_name, """
      [source: "sample.ex", exunit: "test/*_test.exs", sites: :auto, operators: [:boolean_flip]]
      """)

      assert [_, {_, inner}] = Target.load!("sample", modules: ["Top.Inner.g/0"]).variants
      assert inner.from == "false"
      assert [_, _, _] = Target.load!("sample", modules: ["Top.*"]).variants
      assert [_, {_, quoted}] = Target.load!("sample", modules: ["Top"], macros: true).variants
      assert quoted.function == "generate/0"

      assert [_, {_, protocol}] =
               Target.load!("sample", modules: ["SampleProtocol.Float"]).variants

      assert protocol.module == "SampleProtocol.Float"
      assert Mutant.modules(protocol) == ~w(SampleProtocol.Integer SampleProtocol.Float)
      assert Mutant.to_map(protocol)["modules"] == Mutant.modules(protocol)
      assert {:ok, ast} = Mutator.parse(File.read!("sample.ex"), "sample.ex")

      edits = Mutator.sites(ast, modules: ["SampleProtocol.Float"])
      assert Enum.uniq(Enum.map(edits, & &1.module)) == ["SampleProtocol.Float"]

      for opts <- [
            [macros: true, recompile: "sample.ex"],
            [modules: ["Missing"]],
            [exunit: "../outside.exs"],
            [exunit: []],
            [macros: 1]
          ] do
        assert_raise ArgumentError, fn -> Target.load!("sample", opts) end
      end

      File.write!("sample.ex", "defmodule Bad do def f(")
      assert_raise ArgumentError, ~r/sample.ex:1/, fn -> Target.load!("sample") end
    end)
  end

  test "the worker writes only to its own copy, including through local symlinks", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("tmp")
      File.mkdir_p!(".git")
      File.mkdir_p!("deps")
      File.mkdir_p!("test/fixtures/deps")
      File.write!("mix.exs", "")
      File.write!("tmp/project", "")
      File.write!("test/fixtures/deps/data", "original")
      File.ln_s!(Path.expand("test/fixtures/deps/data"), "link")

      work =
        Workdir.with_copy(fn work ->
          copy = Path.join(work, "project")
          refute File.exists?(Path.join(copy, "tmp/project"))
          refute File.exists?(Path.join(copy, ".git"))
          assert File.read_link!(Path.join(copy, "deps")) == Path.expand("deps")
          File.write!(Path.join(copy, "link"), "changed")
          File.mkdir_p!(Path.join(copy, "tmp/sealed"))
          File.write!(Path.join(copy, "tmp/sealed/data"), "private")
          File.chmod!(Path.join(copy, "tmp/sealed"), 0o500)
          assert File.read!(Path.join(copy, "test/fixtures/deps/data")) == "changed"
          work
        end)

      assert File.read!("link") == "original"
      refute File.exists?(work)
    end)
  end

  test "selecting modules directly finds only their sources and module trees include their roots",
       %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.mkdir_p!("lib")
      File.write!("lib/root.ex", "defmodule View do\n def root, do: true\nend")
      File.write!("lib/item.ex", "defmodule View.Item do\n def item, do: true\nend")
      File.write!("lib/other.ex", "defmodule Viewer do\n def other, do: false\nend")
      opts = [modules: ["View.*"], exunit: "test/*_test.exs"]
      target = Target.load!("view", opts)
      assert Enum.sort(target.modules) == Enum.sort([View, View.Item])
      assert target.sources == ~w(lib/item.ex lib/root.ex)
      assert target.asts |> Map.keys() |> Enum.sort() == target.sources
      assert_raise ArgumentError, fn -> Target.load!("view", modules: ["View"]) end
    end)
  end
end
