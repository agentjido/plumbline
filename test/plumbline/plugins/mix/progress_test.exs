defmodule Plumbline.Plugins.Mix.Test.ProgressTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Plumbline.Plugins.Mix.Test.{Events, Progress}

  test "a tick reports the oldest active location without disclosing the test name" do
    {:ok, initial} = Progress.init([])

    test = %{
      module: __MODULE__,
      name: :private,
      tags: %{file: Path.expand("test/slow_test.exs"), line: 33}
    }

    {:noreply, running} = Progress.handle_cast({:test_started, test}, initial)
    output = tick(running)
    assert output =~ ~r/PLUMBLINE_PROGRESS ExUnit \d+s · 0 finished · 0 failed/
    assert output =~ ~s("test/slow_test.exs":33)
    refute output =~ "private"
    assert capture_io(:stderr, fn -> Enum.into([output], %Progress{}) end) =~ "slow_test.exs"
    assert Events.clean("diagnostic" <> output) == "diagnostic"

    done =
      Enum.reduce(
        [{:failed, []}, {:excluded, "filter"}, {:skipped, "skip"}, nil],
        running,
        fn status, acc ->
          {:noreply, state} =
            Progress.handle_cast({:test_finished, Map.put(test, :state, status)}, acc)

          state
        end
      )

    summary = tick(done)
    assert summary =~ "2 finished · 1 failed"
    refute summary =~ "slow_test"
  end

  test "only complete progress lines go to stderr, even across split bytes" do
    marker = "PLUMBLINE_PROGRESS ExUnit 10s · 7 finished · 0 failed\n"
    escaped = "PLUMBLINE_PROGRESS ExUnit 10s · 7 finished · 0 failed · \"\e[31mbad\":33 (3s)\n"
    raw = "test log\n" <> marker <> escaped <> marker
    large = "PLUMBLINE_EXUNIT " <> String.duplicate("a", 65_536)
    chunks = for <<byte <- raw>>, do: <<byte>>

    log =
      capture_io(:stderr, fn ->
        assert Enum.into(chunks ++ [large], %Progress{}) == raw <> large
      end)

    assert log == String.duplicate("ExUnit 10s · 7 finished · 0 failed\n", 2)
  end

  defp tick(state) do
    capture_io(fn -> assert {:noreply, ^state} = Progress.handle_info(:tick, state) end)
  end
end
