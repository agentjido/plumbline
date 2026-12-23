defmodule Plumbline.Plugins.LLM.Analysis do
  @moduledoc false
  alias Plumbline.Plugins.LLM.{Score, Trials}

  @doc "Group recurring failures and link them to the saved answers."
  @spec diagnose(map(), Path.t()) :: map()
  def diagnose(target, path) do
    report = read!(target, path)

    failures =
      for row <- report["trials"], not Score.complete?(row) do
        failed = for name <- target.scenarios, row["results"][name] == false, do: name

        %{
          answer: Trials.path(report["directory"], row),
          kind: row["error"] || "behavioral",
          scenarios: failed,
          reason: row["reason"]
        }
      end

    recurring =
      for failure <- failures, name <- failure.scenarios, do: {name, failure.answer}

    scenarios =
      recurring
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {name, paths} -> %{name: name, count: length(paths), example: hd(paths)} end)
      |> Enum.sort_by(&{-&1.count, &1.name})

    counts = Enum.frequencies_by(failures, & &1.kind)
    lines = for s <- scenarios, do: "#{s.name} failed #{s.count} times. See #{s.example}"
    errors = for f <- failures, f.reason, do: "#{f.kind} in #{f.answer}. #{f.reason}"

    %{
      counts: counts,
      failures: failures,
      scenarios: scenarios,
      message:
        Enum.join(["#{length(failures)} failed or incomplete trials." | lines ++ errors], "\n")
    }
  end

  @doc "Compare the four conditions. Check for fresh sessions on a held-out task."
  @spec compare(map(), Path.t(), Path.t(), :compare | :validate) :: map()
  def compare(target, base, candidate, mode) do
    if mode == :validate and
         File.read!(target.task) == File.read!(Path.join(target.dir, "task.txt")),
       do: Mix.raise("Use --prompt with a distinct held-out task for validation.")

    left = read!(target, base)
    right = read!(target, candidate)
    before = groups!(left, target)
    after_runs = groups!(right, target)

    cells =
      for {key, rows} <- Enum.sort(before),
          do: cell(key, rows, Map.fetch!(after_runs, key), target.scenarios)

    status = status(left, right, cells, target)
    outcome = outcome(status, Enum.filter(cells, & &1.changed))
    total = delta(left["trials"], right["trials"], &Score.complete?/1)
    lines = Enum.map(cells, &describe/1)

    %{
      mode: mode,
      status: status,
      outcome: outcome,
      complete: total,
      conditions: cells,
      message:
        Enum.join(
          ["#{status}. Complete #{total.before} -> #{total.after}. #{outcome}." | lines],
          "\n"
        )
    }
  end

  defp read!(target, path) do
    with {:ok, %{"trials" => rows, "directory" => dir} = report}
         when is_list(rows) and is_binary(dir) <-
           JSON.decode(File.read!(path)),
         true <- report["target"] == target.name and report["prompt"] == target.prompt,
         true <- report["task_sha256"] == Trials.hash(File.read!(target.task)),
         true <- report["tests_sha256"] == Trials.hash(File.read!(target.tests)) do
      check_rows!(rows, target, path)
      report
    else
      _ ->
        Mix.raise(
          "Check target, task, prompt and acceptance tests in #{path}. Recreate with --replay DIR --agent."
        )
    end
  end

  defp check_rows!(rows, target, path) do
    keys = ~w(index context model prompt)
    plan = Trials.plan(Trials.prompts(target))
    if length(rows) != length(plan), do: Mix.raise("Incomplete trial count in #{path}.")

    for {row, expected} <- Enum.zip(rows, plan) do
      unless is_map(row) and Map.take(row, keys) == Map.take(expected, keys) and
               is_binary(row["prompt_sha256"]) and
               (Score.valid?(row, target.scenarios) or
                  (row["error"] in ~w(compilation infrastructure) and is_nil(row["results"]))),
             do: Mix.raise("Incomplete or mismatched trial #{expected["index"]} in #{path}.")
    end
  end

  defp groups!(report, target) do
    rows = report["trials"]

    for row <- rows,
        row["error"] == "infrastructure",
        do: Mix.raise("Incomplete trial #{row["index"]}. Use --diagnose before comparing.")

    for context <- ~w(readme rules) do
      hashes = for row <- rows, row["context"] == context, do: row["prompt_sha256"]

      if length(Enum.uniq(hashes)) != 1,
        do: Mix.raise("Mixed #{context} prompts in #{target.name}.")
    end

    Enum.group_by(rows, &{&1["model"], &1["context"]})
  end

  defp cell({model, context}, left, right, scenarios) do
    models = Enum.uniq_by(left ++ right, & &1["models"])
    if length(models) != 1, do: Mix.raise("Different model versions for #{model}/#{context}.")

    changes =
      for name <- scenarios,
          into: %{},
          do: {name, delta(left, right, &(&1["results"][name] == true))}

    %{
      model: model,
      context: context,
      versions: hd(left)["models"],
      changed: hd(left)["prompt_sha256"] != hd(right)["prompt_sha256"],
      complete: delta(left, right, &Score.complete?/1),
      scenarios: changes
    }
  end

  defp delta(left, right, passed?) do
    a = Enum.count(left, passed?)
    b = Enum.count(right, passed?)
    %{before: a, after: b, delta: b - a}
  end

  defp describe(cell) do
    changes =
      for {name, d} <- Enum.sort(cell.scenarios),
          d.delta != 0,
          do: "#{name} #{d.before}->#{d.after}"

    Enum.join(
      [
        "#{cell.model}/#{cell.context} complete #{cell.complete.before}->#{cell.complete.after}"
        | changes
      ],
      "  "
    )
  end

  defp status(left, right, cells, target) do
    sessions = Enum.map(left["trials"] ++ right["trials"], & &1["session"])
    plan = Trials.plan(Trials.prompts(target))

    current =
      Enum.map(right["trials"], & &1["prompt_sha256"]) == Enum.map(plan, & &1["prompt_sha256"])

    cond do
      not current or left["current"] != true or right["current"] != true ->
        "Diagnostic only. Stale prompts or incomplete evidence"

      not Enum.any?(cells, & &1.changed) ->
        "Diagnostic only. Same prompts"

      Enum.any?(cells, &(&1.versions in [nil, []])) ->
        "Diagnostic only. Unknown models"

      nil in sessions or Enum.uniq(sessions) != sessions ->
        "Diagnostic only. Need independent generations"

      true ->
        "Fresh generations"
    end
  end

  defp outcome("Fresh generations", changed) do
    deltas = for cell <- changed, {_, scenario} <- cell.scenarios, do: scenario.delta

    cond do
      Enum.any?(deltas, &(&1 < 0)) or Enum.any?(changed, &(&1.complete.delta < 0)) -> "Regression"
      Enum.any?(changed, &(&1.complete.delta > 0)) -> "More complete answers"
      true -> "No gain in complete answers"
    end
  end

  defp outcome(_, _), do: "Inconclusive"
end
