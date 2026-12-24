defmodule Mix.Tasks.Plumbline.Llm do
  use Mix.Task
  alias Plumbline.Plugins.LLM.{Analysis, Question, Score, Trials}
  alias Plumbline.Standards.JidoLLM

  @shortdoc "Check an offline reference, replay saved answers or collect new trials"
  @moduledoc """
  Usage: mix plumbline.llm NAME [--prompt VARIANT] [--replay DIR | --live NEW_DIR] [--agent]
         mix plumbline.llm NAME --diagnose REPORT [--prompt VARIANT] [--agent]
         mix plumbline.llm NAME --compare BASE CANDIDATE [--prompt VARIANT] [--agent]
         mix plumbline.llm NAME --validate BASE CANDIDATE --prompt VARIANT [--agent]
         mix plumbline.llm QUESTION [--live NEW_DIR [--provider claude|amp] [--model MODEL] [--trials N] | --replay DIR] [--agent]
         mix plumbline.llm QUESTION (--confirm ID | --resolve ID | --dismiss ID) --reason TEXT [--agent]
         mix plumbline.llm --list

  Use jido_consumer, jido_design or jido_correctness for a group. Record decisions by question.
  With a question, preview its input offline. A live question defaults to one Sonnet session.
  For live questions, --provider amp uses the installed Amp CLI in its default mode. Omit --model.
  Replay checks JSON and citations. A partial review leaves its goal unknown.
  Verify each claim independently. Record the result in --reason.
  With a consumer task, run the reference in a fresh BEAM. No model is called.
  --prompt selects prompts/VARIANT.txt. Only task.txt supplies the default score.
  --replay scores reviewed replies offline. Only matching prompts update evidence.
  Replay runs Elixir code with your OS permissions. Review answers first.
  For consumer tasks --live sends the task and documentation to Claude Code in 20 sessions.
  It saves replies for inspection and uses subscription quota. Scoring is separate.
  Save reports with --replay DIR --agent. Analysis reads reports offline.
  """
  @switches [
    list: :boolean,
    live: :string,
    replay: :string,
    provider: :string,
    model: :string,
    trials: :integer,
    confirm: :string,
    resolve: :string,
    dismiss: :string,
    reason: :string,
    diagnose: :boolean,
    compare: :boolean,
    validate: :boolean,
    prompt: :string,
    agent: :boolean,
    help: :boolean
  ]

  @impl true
  def run(args) do
    case OptionParser.parse(args, strict: @switches, aliases: [h: :help]) do
      {[help: true], [], []} ->
        Mix.shell().info(@moduledoc)

      {[list: true], [], []} ->
        names = Enum.map(JidoLLM.groups() ++ JidoLLM.questions(), &elem(&1, 0))
        Enum.each(Trials.names() ++ names, &Mix.shell().info(&1))

      {opts, [name | files], []} ->
        target = Trials.target!(name, opts[:prompt])
        result = run_target(target, Keyword.drop(opts, [:agent, :prompt]), files)
        report = Map.put(result, :prompt, target.prompt)
        if opts[:agent], do: IO.puts(JSON.encode!(report)), else: Mix.shell().info(result.message)

      _ ->
        Mix.raise(@moduledoc)
    end
  rescue
    e in [ArgumentError, File.Error, JSON.DecodeError] -> Mix.raise(Exception.message(e))
  end

  defp run_target(%{question: _} = target, [], []) do
    input = Question.prompts(target, [])
    %{message: input["question"]}
  end

  defp run_target(%{question: _} = target, [replay: dir], []), do: Question.replay(target, dir)

  defp run_target(%{question: _} = target, [{flag, _} | _] = opts, [])
       when flag in [:confirm, :resolve, :dismiss, :reason], do: Question.decide(target, opts)

  defp run_target(%{question: _} = target, opts, []) do
    Keyword.validate!(opts, [:provider, :model, :trials, :live])
    unless opts[:live], do: Mix.raise(@moduledoc)
    input = Question.prompts(target, opts)
    start_harness!()
    collect(input, opts[:live])
  end

  defp run_target(%{question: _}, _, _), do: Mix.raise(@moduledoc)

  defp run_target(%{scenarios: [], tests: path}, _, _),
    do: Mix.raise("No acceptance tests in #{path}")

  defp run_target(target, [diagnose: true], [file]), do: Analysis.diagnose(target, file)

  defp run_target(target, [{mode, true}], [base, candidate]) when mode in [:compare, :validate],
    do: Analysis.compare(target, base, candidate, mode)

  defp run_target(target, [], []), do: run_target(target, [reference: true], [])

  defp run_target(target, [{key, _}] = opts, []) when key in [:live, :replay, :reference] do
    start_harness!()
    results = Score.evaluate(target, :reference)
    unless Enum.all?(Map.values(results)), do: Mix.raise("Reference failed: #{inspect(results)}")

    execute(target, opts)
  end

  defp run_target(_, _, _), do: Mix.raise(@moduledoc)

  defp start_harness! do
    Mix.Task.run("compile")

    case Application.ensure_all_started(:jido_harness) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        Mix.raise("Add Jido Harness to the project for evals. #{inspect(reason)}")
    end
  end

  defp collect(prompts, dir) do
    invoke = if prompts["provider"] == "amp", do: &Trials.amp/2, else: &Trials.claude/2
    Trials.collect(prompts, dir, invoke)
    %{message: "Review the replies in #{dir} before replay."}
  end

  defp execute(target, opts) do
    cond do
      dir = opts[:live] ->
        collect(Trials.prompts(target), dir)

      dir = opts[:replay] ->
        report = Score.replay(target, dir, &Score.evaluate(target, &1))

        note =
          if report.current,
            do: "Evidence saved.",
            else: "Old prompts or incomplete evidence. Diagnostic only."

        Map.put(report, :message, "#{report.complete}/#{length(report.trials)} complete. #{note}")

      true ->
        %{message: "Reference passed all #{length(target.scenarios)} scenarios."}
    end
  end
end
