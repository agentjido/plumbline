defmodule Plumbline.Plugins.Mutation.ReachTest do
  use ExUnit.Case
  alias Plumbline.Plugins.Mutation.{Mutator, Reach}

  defmodule Sample do
    def positive?(n), do: n > 0
    def negative?(n), do: n < 0
  end

  test "calls in another process count only during this run and missing counters stay unknown" do
    {:ok, ast} =
      Mutator.parse(
        """
        defmodule #{inspect(Sample)} do
          def positive?(n), do: n > 0
          def negative?(n), do: n < 0
          def missing?(n), do: n == 0
        end
        """,
        "sample.ex"
      )

    edits = Mutator.sites(ast)
    positive = "#{inspect(Sample)}.positive?/1"
    negative = "#{inspect(Sample)}.negative?/1"
    assert Sample.negative?(-1)

    {true, calls} =
      Reach.measure(edits, fn -> Task.async(fn -> Sample.positive?(1) end) |> Task.await() end)

    assert calls == %{positive => "called", negative => "uncalled"}

    assert_raise RuntimeError, "stop", fn ->
      Reach.measure(edits, fn -> raise "stop" end)
    end

    assert {:ok, %{^positive => "uncalled", ^negative => "uncalled"}} =
             Reach.measure(edits, fn -> :ok end)
  end
end
