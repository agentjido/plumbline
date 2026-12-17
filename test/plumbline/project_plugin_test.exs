defmodule Plumbline.ProjectPluginTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.Contract.{Observation, Spec}

  @moduletag :tmp_dir

  defmodule Local do
    @behaviour Plumbline.Plugin

    @impl true
    def plan(_, opts) do
      {:ok,
       %Spec{
         args: ["project.probe", opts[:mode]],
         env: [{"PROBE_INPUT", "checked"}],
         output: :capture,
         description: "Exercise the configured command"
       }}
    end

    @impl true
    def decode(_, %{output: "checked\n"}), do: {:ok, %Observation{metrics: %{samples: 1}}}
    def decode(_, _), do: {:error, "missing input"}
  end

  defmodule Simple do
    @behaviour Plumbline.Plugin
    @impl true
    def check, do: {["project.probe", "pass"], "Simple command"}
  end

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.mkdir_p!("cover")
    File.write!("cover/plumbline-run.json", "preserved")

    File.write!("mix.exs", """
    defmodule Probe.MixProject do
      use Mix.Project
      def project, do: [app: :probe, version: "0.1.0", aliases: ["project.probe": &probe/1]]
      defp probe([mode]) do
        IO.puts(if mode == "invalid", do: "invalid", else: System.get_env("PROBE_INPUT", "simple"))
        if mode == "fail", do: System.halt(7)
      end
    end
    """)

    :ok
  end

  test "a planned command keeps its arguments, environment and decoder in agent mode" do
    configure("pass")

    assert %{
             "step" => name,
             "status" => "pass",
             "exit_code" => 0,
             "metrics" => %{"samples" => 1},
             "findings" => []
           } =
             run_agent(:ok)

    assert name == inspect(Local)
    assert File.read!("cover/plumbline-run.json") == "preserved"
  end

  test "a decoder cannot clear a command failure or pass unusable evidence" do
    configure("fail")
    assert %{"status" => "fail", "exit_code" => 7} = run_agent(:fail)
    configure("invalid")

    assert %{
             "status" => "fail",
             "exit_code" => 1,
             "findings" => [%{"message" => "missing input"}]
           } =
             run_agent(:fail)

    assert File.read!("cover/plumbline-run.json") == "preserved"
  end

  test "simple plugins display child output and cannot run when disabled" do
    name = inspect(Simple)
    File.write!(".plumbline.exs", "[plugins: [#{name}]]")
    output = capture_io(fn -> assert :ok = CLI.run(["--only", name]) end)
    assert output =~ "simple"
    assert output =~ "#{name} pass"
    File.write!(".plumbline.exs", "[{#{name}, false}, plugins: [#{name}]]")
    assert_raise Mix.Error, ~r/Unknown step/, fn -> CLI.run(["--only", name]) end
  end

  defp configure(mode) do
    File.write!(".plumbline.exs", "[plugins: [{#{inspect(Local)}, mode: #{inspect(mode)}}]]")
  end

  defp run_agent(expected) do
    run = fn -> CLI.run(["--only", inspect(Local), "--agent"]) end

    capture_io(fn -> capture_io(:stderr, fn -> assert_status(expected, run) end) end)
    |> JSON.decode!()
  end

  defp assert_status(:ok, run), do: assert(:ok = run.())
  defp assert_status(:fail, run), do: assert_raise(Mix.Error, ~r/failed/, run)
end
