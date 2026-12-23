defmodule Plumbline.PluginResolutionTest do
  use ExUnit.Case
  alias Mix.Tasks.Plumbline, as: PlumblineTask
  alias Plumbline.Contract.{Context, Spec}
  alias Plumbline.Plan
  alias Plumbline.Plugin
  alias Plumbline.PluginResolver

  defmodule Dual do
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: raise("do not fall back to check/0")

    @impl true
    def plan(%{root: root}, opts) do
      send(self(), {:plan, root, opts})
      {:ok, struct!(Plumbline.Contract.Spec, args: ["new"], description: "current")}
    end
  end

  defmodule Focused do
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: {["plumbline.coverage", "90"], "team check"}

    @impl true
    def focused(key, spec, agent) do
      send(self(), {:focused, key, spec.description, agent})
      :ok
    end
  end

  @tag :tmp_dir
  test "only the configured provider handles its focused command", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      name = inspect(Focused)
      File.write!(".plumbline.exs", "[plugins: [#{name}]]")
      assert :ok = PlumblineTask.run(["--only", name, "--agent"])
      assert_received {:focused, Focused, "team check", true}
      refute File.exists?("cover/plumbline-run.json")
      File.write!(".plumbline.exs", "[{#{name}, false}, plugins: [#{name}]]")

      assert_raise Mix.Error, ~r/Unknown step/, fn ->
        PlumblineTask.run(["--only", name])
      end

      refute_received {:focused, _, _, _}
    end)
  end

  test "the public tuple and the execution plan both prefer plan/2" do
    assert Plugin.resolve(Dual) == {["new"], "current"}
    assert_received {:plan, _, []}
    refute_received {:plan, _, _}
    assert %Spec{args: ["new"]} = PluginResolver.resolve(Dual, [], Context.current())
    assert_received {:plan, _, []}
    refute_received {:plan, _, _}
  end

  test "bad declarations and recursive commands fail before execution" do
    for fields <- [
          [args: [""]],
          [args: ["plumbline.ci"]],
          [args: ["plumbline"]],
          [args: ~w(do compile + plumbline.ci)],
          [args: ["do", "compile,", "plumbline"]],
          [args: ["cmd", "mix", "plumbline.ci"]],
          [args: ["run", 12]],
          [description: nil],
          [description: " "],
          [description: <<255>>],
          [output: :raw],
          [env: [{"X", 123}]],
          [env: [{"X", "a"}, {"X", "b"}]],
          [env: [{"RESULT", "old"}], result_file: {"RESULT", :required}],
          [result_file: {"MIX_ENV", :required}],
          [settings: nil],
          [inputs: [:unexpected]],
          [result_file: true]
        ] do
      spec = struct!(%Spec{args: ["go"], description: "test"}, fields)
      assert_raise Mix.Error, ~r/Invalid.*Dual/, fn -> Spec.validate!(spec, Dual) end
    end
  end

  defmodule Configurable do
    @behaviour Plumbline.Plugin
    @impl true
    def check(opts \\ []), do: {["check", Keyword.get(opts, :path, "lib")], "check files"}
  end

  test "simple plugins receive only supported settings" do
    assert Plugin.resolve(Configurable) == {["check", "lib"], "check files"}
    assert Plugin.resolve(Configurable, path: "priv") == {["check", "priv"], "check files"}
    assert_raise Mix.Error, ~r/Unsupported/, fn -> Plugin.resolve(:compile, path: "bad") end
  end

  defmodule Optional do
    @behaviour Plumbline.Plugin
    @impl true
    def plan(_, opts) do
      if opts[:bad], do: {:error, "bad option"}, else: {:disabled, "missing input"}
    end
  end

  defmodule Invalid do
    @behaviour Plumbline.Plugin
    @impl true
    def plan(_, _), do: :invalid
  end

  defmodule Incomplete do
    @behaviour Plumbline.Plugin
    @impl true
    def decode(_, _), do: {:error, "no plan"}
  end

  test "one behaviour requires a command source and accepts a plan without check/0" do
    assert Enum.sort(Plugin.behaviour_info(:callbacks)) == [
             check: 0,
             check: 1,
             decode: 2,
             detail: 1,
             focused: 3,
             gap: 3,
             plan: 2,
             progress: 1,
             summary: 1
           ]

    assert_raise Mix.Error, ~r/Incomplete.*plan\/2.*check\/0/, fn ->
      Plugin.resolve(Incomplete)
    end

    assert_raise Mix.Error, ~r/missing input/, fn -> Plugin.resolve(Optional) end
  end

  @tag :tmp_dir
  test "a module adds one command and a top-level option wins", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      baseline = Plan.executions(Plan.current())
      added = %{id: inspect(Dual), provider: Dual, spec: Spec.command({["new"], "current"})}
      File.write!(".plumbline.exs", "[plugins: [#{inspect(Dual)}]]")
      assert {^baseline, [^added]} = Enum.split(Plan.executions(Plan.current()), -1)
      assert_received {:plan, _, []}

      File.write!(".plumbline.exs", """
      [{#{inspect(Dual)}, [limit: 4]}, plugins: [{#{inspect(Dual)}, path: "x", limit: 1}]]
      """)

      assert {^baseline, [^added]} = Enum.split(Plan.executions(Plan.current()), -1)
      assert_received {:plan, _, [path: "x", limit: 4]}
      refute_received {:plan, _, _}
      File.write!(".plumbline.exs", "[{#{inspect(Dual)}, false}, plugins: [#{inspect(Dual)}]]")
      assert Plan.executions(Plan.current()) == baseline
      refute_received {:plan, _, _}
    end)
  end

  @tag :tmp_dir
  test "one plan reads the project once and keeps implicit checks optional", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      File.write!(".plumbline.exs", """
      send(self(), :read_config)
      [inventory: [components: ["Demo"]], plugins: [#{inspect(Dual)}]]
      """)

      plan = Plan.current()
      assert_received :read_config
      refute_received :read_config
      assert {:inventory, "no explicit opt-in", nil} in plan
      assert Enum.count(Plan.executions(plan), &(&1.provider == Dual)) == 1
      refute_received :read_config
    end)
  end

  @tag :tmp_dir
  test "invalid or conflicting entries fail while planning", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      for {entries, message} <- [
            {"[#{inspect(Dual)}, #{inspect(Dual)}]", "Duplicate"},
            {"[Missing.PlumblinePlugin]", "Missing.PlumblinePlugin"},
            {"[{#{inspect(Dual)}, limit: 1, limit: 2}]", "Duplicate"},
            {"[#{inspect(Invalid)}]", "Invalid plan"},
            {"[#{inspect(Optional)}]", "missing input"},
            {"[{#{inspect(Optional)}, bad: true}]", "bad option"},
            {"[#{inspect(Dual)}, {#{inspect(Dual)}, 1}]", "settings"},
            {"[{Plumbline.Plugins.Credo, strict: :bad}]", "boolean"},
            {"[{Plumbline.Plugins.Xref, unexpected: 2}]", "Invalid settings for :xref"},
            {"[123]", "Invalid plugin"},
            {"[:unknown]", "module"},
            {"true", "list"}
          ] do
        File.write!(".plumbline.exs", "[plugins: #{entries}]")
        error = assert_raise Mix.Error, &Plan.current/0
        assert error.message =~ message
      end
    end)
  end

  test "automatically selected plugins can opt out with a reason" do
    assert {:disabled, "missing input"} = PluginResolver.resolve(Optional, [], Context.current())
  end
end
