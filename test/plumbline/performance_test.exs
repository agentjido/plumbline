defmodule Plumbline.PerformanceTest do
  use ExUnit.Case
  alias Plumbline.{Config, Performance, Project, Recommendation}

  @moduletag :tmp_dir
  defp record(tag, state, time, other \\ %{}) do
    {:ok, acc} = Performance.init(include: [tag])
    {:noreply, ^acc} = Performance.handle_cast({:suite_started, []}, acc)

    test = %{
      tags: %{file: "test/perf/time_test.exs", line: 4},
      name: :"test latency",
      module: Timing,
      state: state,
      time: time
    }

    {:noreply, ^acc} = Performance.handle_cast({:test_finished, test}, acc)
    test = %{test | tags: Map.merge(test.tags, other) |> Map.put(tag, true)}
    {:noreply, acc} = Performance.handle_cast({:test_finished, test}, acc)

    {:noreply, acc} =
      Performance.handle_cast({:test_finished, %{test | name: :"test faster", time: 100}}, acc)

    Performance.handle_cast({:suite_finished, %{}}, acc)
  end

  test "only measured passing runs supply a maximum, independently of inventory", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule TimingPilot.MixProject do
      use Mix.Project
      def project, do: [app: :timing_pilot, version: "0.1.0"]
    end
    """)

    Mix.Project.in_project(:timing_pilot, dir, [build_path: Path.join(dir, "build")], fn _ ->
      standard = Config.standard!("project", performance: [load: 100, bench: 10])

      assess = fn ->
        Project.assess(
          standard: standard,
          command: fn _, _, _ -> flunk("started expensive suite") end
        )
      end

      missing = assess.()
      assert [%{status: :unknown}, %{status: :unknown}] = missing.results
      [first, _] = Recommendation.gaps(missing, standard, nil)
      assert ["mix", "test", "--only", "load" | _] = first["verify"]
      assert first["next_step"] =~ "Missing"

      record(:load, nil, 100_000)
      record(:bench, nil, 12_000)
      result = assess.()
      assert [%{status: :met, actual: 100.0}, %{status: :drift, actual: 12.0}] = result.results
      assert [gap] = Recommendation.gaps(result, standard, nil)
      assert gap["next_step"] =~ "12.0 ms"

      for state <- [{:failed, []}, {:skipped, "skip"}, {:excluded, "exclude"}] do
        record(:bench, state, 1)
        assert [%{status: :met}, %{status: :unknown}] = assess.().results
      end

      record(:bench, nil, 1, %{load: true})
      assert [%{status: :met}, %{status: :unknown}] = assess.().results
      record(:load, nil, 1, %{bench: true})
      assert [%{status: :unknown}, %{status: :unknown}] = assess.().results
      record(:load, nil, 1)
      File.write!("mix.lock", "%{}")
      assert [%{status: :unknown} | _] = assess.().results
    end)
  end

  test "require an explicit positive time budget" do
    for options <- [[], [bench: 0], [load: -1]] do
      assert_raise ArgumentError, fn -> Config.standard!("project", performance: options) end
    end
  end
end
