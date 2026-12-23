defmodule Plumbline.Plugins.PublicAPITest do
  use ExUnit.Case
  alias Plumbline.{API, Assessment, Project}

  @moduletag :tmp_dir
  setup %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "test"))
    :ok
  end

  defp assess(dir, body, modules \\ [Plumbline, Plumbline.Assessment, Plumbline.API]) do
    File.cd!(dir, fn ->
      File.write!("test/example_test.exs", """
      defmodule ExampleTest do
        use Plumbline.APICase, async: true
        #{body}
        test "ordinary test", do: raise("must not be evaluated during discovery")
      end
      """)

      standard = Project.standard!("project", public_api: [modules: modules])

      command = fn "mix", ["compile", "--warnings-as-errors"], _ -> {"", 0} end
      result = Project.assess(standard: standard, command: command)
      assert [%{fact: "compile", status: :met} | api] = result.results
      %{result | results: api}
    end)
  end

  test "drift and uncovered modules have separate findings", %{tmp_dir: dir} do
    result =
      assess(dir, """
      public_api Plumbline do
        @function removed: 1
      end
      """)

    refute Assessment.passed?(result)

    assert [%{status: :drift, evidence: changed}, %{status: :drift, actual: 1, evidence: missing}] =
             result.results

    assert "Plumbline - @function removed: 1" in changed.findings
    assert "Plumbline + @function assess: 2" in changed.findings
    assert missing.findings == ["Plumbline.Assessment"]
  end

  test "visibility changes and removed modules fail the contract", %{tmp_dir: dir} do
    result =
      assess(dir, """
      internal Plumbline
      public_api Plumbline.API do
      end
      """)

    assert [%{actual: 2, evidence: %{output: output}}, _] = result.results
    assert output =~ "expected an internal module"
    assert output =~ "expected a public module"
    assert API.diff(:internal, API.read(Plumbline.Missing)) == ["module is missing"]
  end

  test "a changed arity removes one export and adds another", %{tmp_dir: dir} do
    result =
      assess(
        dir,
        """
        public_api Plumbline do
          @function assess: 1
          @spec assess(Plumbline.Standard.t(), map(), keyword()) :: Plumbline.Assessment.t()
        end
        """,
        [Plumbline]
      )

    assert [%{status: :drift, actual: 2, evidence: evidence}, %{status: :met}] = result.results

    assert evidence.findings == [
             "Plumbline + @function assess: 2",
             "Plumbline - @function assess: 1"
           ]
  end

  test "deny checks the compiled exports even when docs hide them", %{tmp_dir: dir} do
    source = ~S"""
    defmodule PlumblineExportFixture do
      @doc false
      def read(value \\ 1), do: helper(value)
      defp helper(value), do: value

      @doc false
      defmacro expand(value), do: value

      def _raw(value), do: value
      defdelegate count(values), to: Enum
    end
    """

    with_compiled_module(dir, source, fn ->
      for {rules, expected} <- [
            {"@function count: 1\n@deny helper: :all, read: 2", []},
            {"@function count: 1\n@deny read: 0", ["function read/0"]},
            {"@function count: 1\n@deny read: :all", ["function read/0", "function read/1"]},
            {"@function count: 1\n@deny expand: 1", ["macro expand/1"]},
            {"@function count: 1\n@deny :hidden\n@deny read: 0",
             ["function _raw/1", "function read/0", "function read/1", "macro expand/1"]},
            {"@deny count: 1", ["function count/1"]}
          ] do
        result = assess(dir, "public_api PlumblineExportFixture do\n#{rules}\nend", :all)
        assert result.errors == %{}
        assert [changed, %{status: :met}] = result.results
        assert changed.actual == length(expected)

        assert changed.evidence.findings ==
                 Enum.map(expected, &"PlumblineExportFixture ! denied #{&1}")

        assert Assessment.passed?(result) == (expected == [])
      end
    end)
  end

  test "hand-written exports with compiler helper names are still checked", %{tmp_dir: dir} do
    source = """
    defmodule HelperFixture do
      def behaviour_info(value), do: value
      def __struct__(value), do: value
    end
    """

    with_compiled_module(dir, source, fn ->
      result = assess(dir, "public_api HelperFixture do\n@deny :hidden\nend", :all)
      assert [changed, %{status: :met}] = result.results

      assert changed.evidence.findings == [
               "HelperFixture ! denied function __struct__/1",
               "HelperFixture + @function behaviour_info: 1"
             ]
    end)
  end

  test "hidden exports include implementations but exclude generated struct functions" do
    contract = API.contract(quote(do: @deny(:hidden)))

    assert API.changes(Plumbline.Plugins.PublicAPI, contract) == [
             "! denied function check/0",
             "! denied function observe/2",
             "! denied function options!/1",
             "! denied function recommend/1"
           ]

    assert Enum.filter(API.changes(Plumbline.Assessment, contract), &String.starts_with?(&1, "!")) ==
             ["! denied function annotate/2"]
  end

  test "malformed and conflicting rules cannot pass as an empty contract", %{tmp_dir: dir} do
    for rules <- [
          "@deny assess: -1",
          "@deny assess: 256",
          "@deny assess: :any",
          "@deny assess/1",
          "@deny assess: :all\n@function assess: 2",
          "@deny assess: 1\n@spec assess(term()) :: map()",
          "@deny run: 1\n@macro run(a) :: a when a: term()"
        ] do
      result = assess(dir, "public_api Plumbline do\n#{rules}\nend", [Plumbline])
      assert [_ | _] = result.results
      for row <- result.results, do: assert(row.status == :unknown)
      assert result.errors["public_api.changed"] =~ ~r/@deny|both declared and denied/
    end
  end

  test "invalid or ambiguous contracts do not supply measurements", %{tmp_dir: dir} do
    for body <- [
          "public_api Plumbline do",
          "internal Plumbline\ninternal Plumbline",
          "public_api Plumbline",
          "public_api Plumbline do @deny assess: [1) end"
        ] do
      result = assess(dir, body)
      assert [_ | _] = result.results
      for row <- result.results, do: assert(row.status == :unknown)
      assert result.errors["public_api.changed"] =~ "test/example_test.exs:"
    end
  end

  test "bad targets cannot disappear beside a valid contract", %{tmp_dir: dir} do
    for invalid <- [
          "internal @missing",
          "internal",
          "internal __MODULE__.Child",
          "public_api :missing do end",
          "public_api __MODULE__ do end"
        ] do
      result = assess(dir, "internal Plumbline.API\n#{invalid}", [Plumbline.API])
      assert [_ | _] = result.results
      for row <- result.results, do: assert(row.status == :unknown)
      assert result.errors["public_api.changed"] =~ "test/example_test.exs:4"
    end
  end

  test "invalid scopes fail before collection" do
    assert_raise ArgumentError, ~r/modules/, fn ->
      Project.standard!("api", public_api: [modules: []])
    end
  end

  # The consumer compiles in a child VM. The task must work without loading the module.
  defp with_compiled_module(dir, source, run) do
    previous = Code.compiler_options(docs: true, debug_info: true)

    [{module, beam}] =
      try do
        Code.compile_string(source)
      after
        Code.compiler_options(previous)
      end

    :code.delete(module)
    :code.purge(module)

    Mix.Project.in_project(:export_fixture, dir, [build_path: Path.join(dir, "build")], fn _ ->
      path = Mix.Project.compile_path()
      File.mkdir_p!(path)
      File.write!(Path.join(path, "#{module}.beam"), beam)
      assert :code.where_is_file(~c"#{module}.beam") == :non_existing
      run.()
      assert :code.is_loaded(module) == false
    end)
  end

  test "opaque types hide their definition and macros omit the implicit caller", %{tmp_dir: dir} do
    source = """
    defmodule ContractSample do
      @opaque token :: integer()
      @spec identity(a) :: a when a: term()
      defmacro identity(value), do: value
    end
    """

    with_compiled_module(dir, source, fn ->
      path = Path.join(Mix.Project.compile_path(), "Elixir.ContractSample.beam")

      assert API.read(path) ==
               API.normalize("@opaque token: 0\n@macro identity(a) :: a when a: term()")

      File.write!(path, "invalid")
      assert_raise ArgumentError, ~r/cannot read docs/, fn -> API.read(path) end
      File.rm!(path)
      assert API.read(path) == :missing
    end)
  end

  test "an empty contract still detects new exports" do
    assert API.contract(nil) == {[], []}
    assert API.diff(API.normalize(nil), ["@function new: 0"]) == ["+ @function new: 0"]
  end
end
