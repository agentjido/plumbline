defmodule Plumbline.Mutation.ReachTest do
  use ExUnit.Case

  alias Plumbline.Mutation.{Mutator, Reach}

  defmodule Price do
    def valid?, do: false
    def valid?(amount), do: positive?(amount)
    defp positive?(amount), do: amount > 0
    defmacro enabled, do: true
  end

  defmodule Limit do
    def valid?(amount), do: amount <= 100
  end

  @mfa {Price, :valid?, 1}

  setup do
    {:ok, ast} = Mutator.parse(File.read!(__ENV__.file), __ENV__.file)
    modules = [inspect(Price), inspect(Limit)]
    %{mutants: Mutator.sites(ast, modules: modules, macros: true)}
  end

  test "counts private and public functions across processes by module, name and arity", ctx do
    refute Price.valid?()
    assert Limit.valid?(10)

    assert {true, calls} =
             Reach.measure(ctx.mutants, fn ->
               Task.async(fn -> Price.valid?(10) end) |> Task.await()
             end)

    assert calls == %{
             "#{inspect(Price)}.valid?/0" => "uncalled",
             "#{inspect(Price)}.valid?/1" => "called",
             "#{inspect(Price)}.positive?/1" => "called",
             "#{inspect(Limit)}.valid?/1" => "uncalled"
           }
  end

  test "omits macros, shared implementations and unavailable functions", ctx do
    site = Enum.find(ctx.mutants, &(&1.function == "enabled/0"))

    unavailable = [
      site,
      %{site | function: nil},
      %{site | function: "missing/1"},
      %{site | function: "valid?/1", module: "Plumbline.Missing"},
      %{site | function: "valid?/1", modules: [inspect(Price), inspect(Limit)]}
    ]

    assert {:ok, %{}} == Reach.measure(unavailable, fn -> :ok end)
  end

  test "retains prior counters and removes its own on success and proof failure", ctx do
    session = :trace.session_create(__MODULE__, self(), [])

    try do
      :trace.function(session, @mfa, true, [:call_count])
      prior = :trace.session_info(@mfa)
      assert Price.valid?(10)
      assert {true, _} = Reach.measure(ctx.mutants, fn -> Price.valid?(20) end)
      assert :trace.session_info(@mfa) == prior
      assert :trace.info(session, @mfa, :call_count) == {:call_count, 2}

      assert_raise ArgumentError, "proof failed", fn ->
        Reach.measure(ctx.mutants, fn ->
          send(self(), :proof)
          raise ArgumentError, "proof failed"
        end)
      end

      assert_received :proof
      refute_received :proof
      assert :trace.session_info(@mfa) == prior
    after
      :trace.session_destroy(session)
    end
  end

  test "a lost trace session cannot replay the proof or report zero calls", ctx do
    result =
      Reach.measure(ctx.mutants, fn ->
        send(self(), :proof)
        session = Enum.find(:trace.session_info(@mfa), &match?({Reach, _}, &1))
        assert :trace.session_destroy(session)
        :passed
      end)

    assert result == {:passed, %{}}
    assert_received :proof
    refute_received :proof
  end
end
