defmodule Plumbline.Mutation.Worker do
  @moduledoc """
  Execute one group in a disposable test VM. Every test runs against the
  original and against each compiled change. A worker can publish results
  only after the original passes again.
  """

  alias Plumbline.Mutation.{Matrix, Source, Suite}

  @doc "Read the private request and return a report through a separate file."
  @spec main(module()) :: :ok
  def main(unit \\ ExUnit) do
    dir = System.fetch_env!("PLUMBLINE_WORKER")
    System.delete_env("PLUMBLINE_WORKER")
    subject = Path.join(dir, "request") |> File.read!() |> JSON.decode!()
    result = run!(subject, unit)
    File.write!(Path.join(dir, "result"), JSON.encode!(result), [:exclusive])
  end

  @doc "Compile one expression at a time. Apply an outer deadline to setup and compilation."
  @spec run!(map(), module()) :: map()
  def run!(subject, unit \\ ExUnit) do
    budget = max(30_000, subject["timeout_ms"] * (2 + map_size(subject["tests"])))
    {plan, mutants} = bounded(fn -> Source.prepare!(subject) end, budget)
    context = bounded(fn -> Suite.open!(subject, unit) end, budget)
    {us, baseline} = :timer.tc(fn -> bounded(fn -> Suite.verify!(context) end, budget) end)

    results =
      Enum.map(mutants, fn mutant ->
        bounded(fn -> attempt(plan, mutant, context, subject["macros"]) end, budget)
      end)

    final = bounded(fn -> Suite.verify!(context) end, budget)
    if final != baseline, do: Mix.raise("The restored proof inventory changed. Discard the run.")

    Matrix.build(subject, results, baseline, plan.files, div(us, 1000))
  end

  defp attempt(plan, mutant, context, macros) do
    with :ok <- Source.compile(plan, mutant),
         :ok <- reload(context, macros) do
      {_, outcomes} = Suite.run!(context)
      Matrix.verdict(mutant, outcomes)
    else
      {:error, reason} -> %{mutant | replacement: nil, verdict: :invalid, reason: reason}
    end
  after
    Source.restore!(plan)
    if reload(context, macros) != :ok, do: Mix.raise("Could not restore the test macros.")
  end

  defp reload(context, true), do: Suite.reload!(context)
  defp reload(_, false), do: :ok

  defp bounded(fun, budget) do
    task = Task.async(fun)

    case Task.yield(task, budget) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _ -> Mix.raise("The worker exceeded its deadline. Discard the incomplete run.")
    end
  end
end
