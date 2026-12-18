defmodule Plumbline.Mutation.Worker do
  @moduledoc """
  Execute one group in a disposable test VM. Run the proofs first. Optional
  controls only see the surviving changes. Each suite must pass against the
  original before and after its changes.
  """

  alias Plumbline.Mutation.{Controls, Matrix, Reach, Source, Suite}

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
    budget = budget(subject, subject["tests"])
    {plan, mutants} = bounded(fn -> Source.prepare!(subject) end, budget)
    context = bounded(fn -> Suite.open!(subject, unit) end, budget)
    macros = subject["macros"]

    {us, {baseline, reach}} =
      :timer.tc(fn -> bounded(fn -> measure(context, mutants, macros) end, budget) end)

    results = Enum.map(mutants, &prove(plan, &1, context, macros, budget))

    restored!(context, baseline, budget)
    report = Matrix.build(subject, results, baseline, plan.files, div(us, 1000))
    report = Map.put(report, "reach", reach)

    if subject["controls"] in [nil, []] do
      report
    else
      survivors = for {m, %{verdict: :survived}} <- Enum.zip(mutants, results), do: m
      suite = bounded(fn -> Suite.controls!(subject, unit) end, budget)
      controls = compare!(suite, plan, survivors, budget(subject, suite.tests))
      Map.put(report, "controls", controls)
    end
  end

  defp measure(context, _, true), do: {Suite.verify!(context), %{}}

  defp measure(context, mutants, false),
    do: Reach.measure(mutants, fn -> Suite.verify!(context) end)

  defp prove(plan, mutant, context, macros, budget) do
    case bounded(fn -> attempt(plan, mutant, context, macros) end, budget) do
      {:ok, outcomes} -> Matrix.verdict(mutant, outcomes)
      {:error, reason} -> %{mutant | replacement: nil, verdict: :invalid, reason: reason}
    end
  end

  defp compare!(suite, plan, survivors, budget) do
    tests = bounded(fn -> Suite.verify!(suite) end, budget)

    results =
      for mutant <- survivors, into: %{} do
        result = bounded(fn -> attempt(plan, mutant, suite, false) end, budget)
        {mutant.id, Controls.verdict!(mutant.id, result)}
      end

    restored!(suite, tests, budget)
    %{"files" => suite.files, "tests" => tests, "results" => results}
  end

  defp restored!(suite, baseline, budget) do
    final = bounded(fn -> Suite.verify!(suite) end, budget)
    if final != baseline, do: Mix.raise("The restored test inventory changed. Discard the run.")
  end

  defp attempt(plan, mutant, context, macros) do
    with :ok <- Source.compile(plan, mutant),
         :ok <- reload(context, macros) do
      {_, outcomes} = Suite.run!(context)
      {:ok, outcomes}
    end
  after
    Source.restore!(plan)
    if reload(context, macros) != :ok, do: Mix.raise("Could not restore the test macros.")
  end

  defp reload(context, true), do: Suite.reload!(context)
  defp reload(_, false), do: :ok

  defp budget(subject, tests), do: max(30_000, subject["timeout_ms"] * (2 + map_size(tests)))

  defp bounded(fun, budget) do
    task = Task.async(fun)

    case Task.yield(task, budget) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _ -> Mix.raise("The worker exceeded its deadline. Discard the incomplete run.")
    end
  end
end
