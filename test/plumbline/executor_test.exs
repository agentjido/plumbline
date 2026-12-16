defmodule Plumbline.ExecutorTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Plumbline.Contract.{Execution, Observation, Spec}
  alias Plumbline.Executor

  defmodule Check do
    @behaviour Plumbline.Plugin
    @impl true
    def plan(_, _), do: {:ok, %Spec{args: ["sample"], description: "example"}}

    @impl true
    def decode(_, %Execution{output: "invalid"}), do: {:ok, %Observation{metrics: %{score: :bad}}}
    def decode(_, %Execution{output: "error"}), do: {:error, "no total"}
    def decode(_, %Execution{output: "crash"}), do: raise("broken decoder")
    def decode(_, %Execution{output: "exit"}), do: exit(:failed)
    def decode(_, %Execution{output: "bad text"}), do: {:error, <<255>>}

    def decode(_, %Execution{output: "duplicate"}),
      do: {:ok, %Observation{metrics: %{"count" => 1, count: 2}}}

    def decode(_, %Execution{output: value, result_file: file}) do
      {:ok,
       %Observation{metrics: %{count: String.to_integer(value)}, findings: [file || "review"]}}
    end
  end

  defp item(opts) do
    {:ok, spec} = Check.plan(nil, [])
    %{id: "example", provider: Check, spec: struct!(spec, opts)}
  end

  test "capture passes output and a unique file to the decoder without losing a nonzero exit" do
    check = item(output: :capture, env: [{"SAMPLE", "yes"}], result_file: {"RESULT", :required})

    run = fn "mix", ["sample"], opts ->
      env = Map.new(opts[:env])
      assert env["SAMPLE"] == "yes"
      assert env["MIX_ENV"] == "test"
      File.write!(env["RESULT"], "repair")
      send(self(), {:path, env["RESULT"]})
      {"42", 7}
    end

    capture_io(fn ->
      for _ <- 1..2 do
        result = Executor.run(check, run)
        assert result.exit_code == 7
        assert result.metrics == %{"count" => 42}
        assert result.findings == [%{"message" => "repair"}]
      end
    end)

    assert_received {:path, first}
    assert_received {:path, second}
    refute first == second
    refute File.exists?(first)
    refute File.exists?(second)
  end

  test "decoder and result file errors fail the check and clean up" do
    capture_io(:stderr, fn ->
      capture_io(fn ->
        for text <- ["error", "invalid", "crash", "duplicate", "bad text", "exit"] do
          result = Executor.run(item(output: :capture), fn _, _, _ -> {text, 0} end)
          assert result.exit_code == 1
          assert [%{"message" => message}] = result.findings
          assert message != ""
        end

        file = item(output: :capture, result_file: {"RESULT", :required})
        assert %{exit_code: 1} = Executor.run(file, fn _, _, _ -> {"42", 0} end)
        assert %{exit_code: 7} = Executor.run(file, fn _, _, _ -> {"42", 7} end)

        assert %{exit_code: 1} =
                 Executor.run(file, fn _, _, opts ->
                   path = Map.fetch!(Map.new(opts[:env]), "RESULT")
                   File.write!(path, "error")
                   send(self(), {:path, path})
                   raise "command failed"
                 end)

        assert_received {:path, path}
        refute File.exists?(path)
      end)
    end)
  end

  test "the default command streams output and preserves the child status" do
    check = %{item([]) | provider: nil}

    assert %{exit_code: 3, metrics: %{}, findings: []} =
             Executor.run(check, fn _, _, opts ->
               assert opts[:into]
               {"", 3}
             end)
  end

  @tag :tmp_dir
  test "a decoder exit cannot skip the next check", %{tmp_dir: dir} do
    File.cd!(dir, fn ->
      plan = [
        {Check, "test", item(output: :capture).spec},
        {:later, "after", Spec.command({["later"], "later"})}
      ]

      capture_io(:stderr, fn ->
        capture_io(fn ->
          report =
            Plumbline.Runner.run(plan, fn
              _, ["sample"], _ -> {"exit", 7}
              _, ["later"], _ -> {"", 0}
            end)

          assert report.failures == [inspect(Check)]
          assert report.observations[inspect(Check)].exit_code == 7
          assert report.observations["later"].exit_code == 0
        end)
      end)
    end)
  end
end
