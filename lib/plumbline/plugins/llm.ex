defmodule Plumbline.Plugins.LLM do
  @moduledoc false
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Evidence, Plugin}
  alias Plumbline.Plugins.LLM.{Question, Score, Trials}

  @impl true
  def check, do: checks([])

  @doc "Read saved reviews for complete implementations and each acceptance test."
  @spec checks(keyword()) :: [Check.t()]
  def checks(opts) do
    opts = Keyword.validate!(opts, [:targets])
    names = Keyword.get_lazy(opts, :targets, &Trials.names/0)

    unless is_list(names) and names != [] and Enum.uniq(names) == names,
      do: raise(ArgumentError, "expected unique eval targets under test/plumbline/evals/")

    Enum.flat_map(names, &reviews(Trials.target!(&1)))
  end

  defp reviews(%{question: names}) when is_list(names),
    do: Enum.flat_map(names, &reviews(Trials.target!(&1)))

  defp reviews(%{name: name, question: _}), do: [review(name, "findings", max: 0)]

  defp reviews(%{name: name, scenarios: scenarios}) do
    complete = review(name, "complete", min: 1)
    [complete | Enum.map(scenarios, &review(name, "failures." <> slug(&1), max: 0))]
  end

  defp slug(name), do: String.replace(name, ~r/[^\w-]+/, "_")

  defp review(name, suffix, rule) do
    check = Check.new!(:required, "llm.#{name}.#{suffix}", rule)
    %{check | metadata: %{provider: {__MODULE__, [target: name]}}}
  end

  @impl true
  def observe(keys, opts) do
    name = Keyword.fetch!(opts, :target)

    case Trials.target!(name) do
      %{question: _} = target -> Question.observe(target, keys)
      target -> scores(target, keys)
    end
  end

  defp scores(%{name: name} = target, keys) do
    path = Evidence.llm(name)

    with {:ok, raw} <- File.read(path),
         {:ok, %{"fingerprint" => hash, "trials" => rows} = report} <- JSON.decode(raw),
         nil <- report["prompt"],
         true <- hash == Evidence.eval_key(target),
         plan = Trials.plan(Trials.prompts(target)),
         true <- valid?(rows, plan, target.scenarios) do
      summaries = summaries(target, rows)
      facts = Map.new(keys, &{&1, elem(Map.fetch!(summaries, &1), 0)})
      evidence = Map.new(keys, &{&1, elem(Map.fetch!(summaries, &1), 1)})
      {facts, evidence: evidence}
    else
      _ -> missing(keys, name)
    end
  rescue
    File.Error -> missing(keys, name)
  end

  defp missing(keys, name) do
    Plugin.result(keys, {:error, "Missing, stale or incomplete eval evidence for #{name}."})
  end

  defp valid?(rows, plan, scenarios) do
    scenarios != [] and is_list(rows) and length(rows) == length(plan) and
      Enum.zip(rows, plan)
      |> Enum.all?(fn
        {row, expected} ->
          Score.valid?(row, scenarios) and
            Map.take(Map.put_new(row, "prompt", nil), Map.keys(expected)) == expected
      end)
  end

  defp summaries(target, rows) do
    scenarios =
      for title <- target.scenarios, into: %{} do
        failed = for row <- rows, not row["results"][title], do: row["index"]
        evidence = %{scenario: title, failed_trials: failed, total: length(rows)}
        {"llm.#{target.name}.failures.#{slug(title)}", {length(failed), evidence}}
      end

    complete = Enum.count(rows, &Score.complete?/1)
    evidence = %{complete: complete, total: length(rows), trials: rows}
    Map.put(scenarios, "llm.#{target.name}.complete", {complete / length(rows), evidence})
  end

  @impl true
  def recommend(%{fact: "llm." <> suffix} = row) do
    [name, metric] = String.split(suffix, ".", parts: 2)

    if metric == "findings", do: Question.recommend(name, row), else: advise(name, row)
  end

  defp advise(name, row) do
    step =
      case row do
        %{status: :unknown} ->
          "Check the reference, then replay reviewed replies with mix plumbline.llm #{name} --replay DIR."

        %{evidence: %{scenario: title, failed_trials: [first | _]}} ->
          "Compare trial #{first} with the task and the #{title} acceptance test. Identify the first mismatch."

        _ ->
          "Compare the failed scenarios with the reference and the documentation for #{name}."
      end

    {step, ["mix", "plumbline.llm", name]}
  end

  @impl true
  def prompt(%{verify: args} = row) do
    task =
      if String.ends_with?(row[:fact] || "", ".findings") do
        Question.advice(row)
      else
        "Run the offline reference with `#{Enum.join(args, " ")}`. Compare the task, public docs and scenario evidence. " <>
          "Replay saved answers if available. Keep the acceptance tests intact. Get approval before live trials."
      end

    Plumbline.Prompt.gap(row, task)
  end
end
