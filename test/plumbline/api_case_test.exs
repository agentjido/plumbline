defmodule Plumbline.APICaseTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline.Api.Generate
  alias Plumbline.API
  alias Plumbline.APICase

  @tag :tmp_dir
  test "generation matches reviewed tests and refuses to replace them", %{tmp_dir: dir} do
    compiled = Mix.Project.compile_path()

    File.cd!(dir, fn ->
      File.mkdir_p!(Mix.Project.compile_path())

      for {name, file} <- [
            {"Plumbline", "plumbline_test.exs"},
            {"Plumbline.Assessment", "plumbline/assessment_test.exs"},
            {"Plumbline.Check", "plumbline/check_test.exs"},
            {"Plumbline.Standard", "plumbline/standard_test.exs"},
            {"Plumbline.Plugin", "plumbline/plugin_test.exs"},
            {"Plumbline.APICase", "plumbline/api_case_test.exs"}
          ] do
        if compiled != Mix.Project.compile_path() do
          beam = "Elixir.#{name}.beam"
          File.cp!(Path.join(compiled, beam), Path.join(Mix.Project.compile_path(), beam))
        end

        path = Path.join("test/plumbline/api", file)
        assert capture_io(fn -> Generate.run([name]) end) =~ "Created #{path}"
        assert File.read!(path) == File.read!(Path.join([__DIR__, "api", file]))

        File.write!(path, "# reviewed")
        assert_raise Mix.Error, ~r/Refusing to overwrite/, fn -> Generate.run([name]) end
        assert File.read!(path) == "# reviewed"
      end
    end)
  end

  test "accepts one module from this project only" do
    assert_raise Mix.Error, ~r/Usage/, fn -> Generate.run([]) end
    assert_raise Mix.Error, ~r/Usage/, fn -> Generate.run(["Plumbline", "--force"]) end
    assert_raise Mix.Error, ~r/Expected an Elixir module/, fn -> Generate.run(["../Demo"]) end
    assert_raise Mix.Error, ~r/No compiled module/, fn -> Generate.run(["Enum"]) end
    assert_raise ArgumentError, ~r/Cannot read public API/, fn -> API.declarations(UnknownAPI) end
  end

  test "reports added and removed arities and changed signatures" do
    expected = """
    @function assess: 1
    @spec assess(Plumbline.Standard.t(), map(), keyword()) :: map()
    """

    assert APICase.diff(Plumbline, expected) == [
             "- @function assess: 1",
             "- @spec assess(Plumbline.Standard.t(), map(), keyword()) :: map()",
             "+ @function assess: 2",
             "+ @spec assess(Plumbline.Standard.t(), map(), keyword()) :: Plumbline.Assessment.t()"
           ]
  end

  test "ignores declaration order, formatting and union order" do
    expected =
      Plumbline.Check
      |> API.declarations()
      |> Enum.reverse()
      |> Enum.join("\n\n")
      |> String.replace(":critical | :warning | :info", ":info | :warning | :critical")

    assert expected =~ ":info | :warning | :critical"
    assert APICase.diff(Plumbline.Check, expected) == []
  end

  test "detects callback optionality and changes to a referenced public type" do
    expected =
      Plumbline.Plugin
      |> contract()
      |> String.replace("@optional_callbacks check: 1", "")
      |> String.replace("[String.t(), ...]", "[String.t()]")

    assert APICase.diff(Plumbline.Plugin, expected) == [
             "- @type command() :: {[String.t()], String.t()}",
             "+ @optional_callbacks check: 1",
             "+ @type command() :: {[String.t(), ...], String.t()}"
           ]
  end

  @tag :tmp_dir
  test "captures struct keys, opaque arity, overloads, macros and visible default arities", %{
    tmp_dir: dir
  } do
    source = ~S"""
    defmodule PlumblineAPIExample do
      @enforce_keys [:id]
      defstruct [:label, :id]
      @opaque box(a) :: {:box, a}
      @typedoc false
      @type internal() :: integer()
      @doc false
      def hidden(opts \\ []), do: opts
      @spec get(atom()) :: atom()
      @spec get(integer()) :: integer()
      def get(value \\ :default), do: value
      @spec wrap(a) :: a when a: term()
      defmacro wrap(value), do: value
      @macrocallback build(atom()) :: Macro.t()
      @optional_callbacks build: 1
    end
    """

    path = Path.join(dir, "sample.ex")
    File.write!(path, source)
    previous = Code.compiler_options(docs: true, debug_info: true)
    on_exit(fn -> Code.compiler_options(previous) end)

    assert {:ok, [module], _} =
             Kernel.ParallelCompiler.compile_to_path([path], dir, return_diagnostics: true)

    Code.prepend_path(dir)

    on_exit(fn ->
      Code.delete_path(dir)
      :code.delete(module)
      :code.purge(module)
    end)

    expected = """
    @struct id: :required, label: :optional
    @opaque box: 1
    @function get: 0
    @spec get(atom()) :: atom()
    @spec get(integer()) :: integer()
    @macro wrap(a) :: a when a: term()
    @macrocallback build(atom()) :: Macro.t()
    @optional_callbacks build: 1
    """

    assert APICase.diff(module, expected) == []
    assert [_] = APICase.diff(module, String.replace(expected, "@spec get(atom()) :: atom()", ""))
  end

  defp contract(module), do: Enum.join(API.declarations(module), "\n")
end
