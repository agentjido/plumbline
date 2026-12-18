defmodule Plumbline.Mutation.Reach do
  @moduledoc """
  Count calls to the original functions while the selected proofs run.
  The session covers all processes in the disposable worker VM. A call
  does not prove that the test ran a particular branch or expression.
  """

  alias Plumbline.Mutation.Mutant

  @doc "Run the proof once. Omit any function with no reliable counter."
  @spec measure([Mutant.t()], (-> result)) :: {result, %{String.t() => String.t()}}
        when result: term()
  def measure(mutants, verify) do
    session = optional(fn -> :trace.session_create(__MODULE__, self(), []) end)

    try do
      counters = if session, do: start(session, mutants), else: []
      baseline = verify.()
      {baseline, read(session, counters)}
    after
      if session, do: optional(fn -> :trace.session_destroy(session) end)
    end
  end

  defp start(session, mutants) do
    targets =
      mutants
      |> Enum.filter(&(&1.modules == []))
      |> Enum.group_by(& &1.module, & &1.function)

    for {module, _} <- :code.all_loaded(),
        functions = targets[inspect(module)],
        {name, arity} <- optional(fn -> :erlang.get_module_info(module, :functions) end) || [],
        signature = "#{name}/#{arity}",
        signature in functions,
        mfa = {module, name, arity},
        optional(fn -> :trace.function(session, mfa, true, [:call_count]) end) == 1,
        do: {"#{inspect(module)}.#{signature}", mfa}
  end

  defp read(session, counters) do
    for {key, mfa} <- counters,
        {:call_count, count} when is_integer(count) <-
          [optional(fn -> :trace.info(session, mfa, :call_count) end)],
        into: %{},
        do: {key, if(count > 0, do: "called", else: "uncalled")}
  end

  defp optional(fun) do
    fun.()
  rescue
    _ in [ArgumentError, UndefinedFunctionError, SystemLimitError] -> nil
  end
end
