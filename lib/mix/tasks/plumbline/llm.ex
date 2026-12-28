defmodule Mix.Tasks.Plumbline.Llm do
  use Mix.Task
  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.Evidence
  alias Plumbline.Plugins.LLM.{Analysis, Climb, Question, Score, Trials}
  alias Plumbline.Standards.JidoLLM

  @shortdoc "Preview a spec, run a bounded climb or evaluate model replies"
  @moduledoc """
  Usage: mix plumbline.llm --climb --spec NAME [--provider codex --live NEW_DIR [--limit N]] [--agent]
         mix plumbline.llm NAME [--prompt VARIANT] [--replay DIR | --live NEW_DIR] [--agent]
         mix plumbline.llm NAME --diagnose REPORT [--prompt VARIANT] [--agent]
         mix plumbline.llm NAME --compare BASE CANDIDATE [--prompt VARIANT] [--agent]
         mix plumbline.llm NAME --validate BASE CANDIDATE --prompt VARIANT [--agent]
         mix plumbline.llm QUESTION [--live NEW_DIR [--provider claude|amp] [--model MODEL] [--trials N] | --replay DIR] [--agent]
         mix plumbline.llm QUESTION (--confirm ID | --resolve ID | --dismiss ID) --reason TEXT [--agent]
         mix plumbline.llm --all (--live NEW_DIR --provider amp|claude | --replay DIR) [--agent]
         mix plumbline.llm --list

  Only --live NEW_DIR starts model sessions. The directory must be new.
  A spec preview displays the prompt locally. A live climb sends guidance, selected
  contracts, test support and Elixir source to Codex. Set CODEX_BIN to the absolute
  native executable path. macOS sandbox-exec is required. The default limit is one.
  --all --live NEW_DIR with a provider runs three sessions and replays the replies immediately.
  --all --replay DIR checks a previous batch offline. No consumer trials are included.

  Use jido_consumer, jido_design or jido_correctness for a group. Record decisions by question.
  With a question, preview its input offline. A live question defaults to one Sonnet session.
  For live questions, --provider amp uses the installed Amp CLI in its default mode. Omit --model.
  Replay checks JSON and citations. A partial review leaves the result unknown.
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
    climb: :boolean,
    spec: :string,
    limit: :integer,
    list: :boolean,
    all: :boolean,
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
    CLI.utf8_output()

    case OptionParser.parse(args, strict: @switches, aliases: [h: :help]) do
      {[help: true], [], []} ->
        Mix.shell().info(@moduledoc)

      {[list: true], [], []} ->
        names = Enum.map(JidoLLM.groups() ++ JidoLLM.questions(), &elem(&1, 0))
        Enum.each(Trials.names() ++ names, &Mix.shell().info(&1))

      {opts, [], []} when opts != [] ->
        dispatch(opts)

      {opts, [name | files], []} ->
        if opts[:all] || Keyword.take(opts, [:climb, :limit, :spec]) != [],
          do: Mix.raise(@moduledoc)

        target = Trials.target!(name, opts[:prompt])
        result = run_target(target, Keyword.drop(opts, [:agent, :prompt]), files)
        print(Map.put(result, :prompt, target.prompt), opts)

      _ ->
        Mix.raise(@moduledoc)
    end
  rescue
    e in [ArgumentError, File.Error, JSON.DecodeError] -> Mix.raise(Exception.message(e))
  end

  defp dispatch(opts) do
    cond do
      opts[:climb] -> Climb.run(opts)
      Keyword.take(opts, [:limit, :spec, :climb]) != [] -> Mix.raise(@moduledoc)
      true -> run_batch(opts)
    end
  end

  defp print(report, opts) do
    if opts[:agent], do: IO.puts(JSON.encode!(report)), else: Mix.shell().info(report.message)
  end

  defp run_batch(opts) do
    unless opts[:all], do: Mix.raise(@moduledoc)
    result = review_all(Keyword.drop(opts, [:all, :agent]), provider(opts[:provider]))
    print(result, opts)
    if Enum.any?(result.groups, & &1[:error]), do: exit({:shutdown, 1})
  end

  @doc false
  def review_all(opts, invoke) do
    dir = batch_dir!(opts)

    groups =
      for {name, _} <- JidoLLM.groups() do
        path = Path.join(dir, name)
        IO.puts(:stderr, "Reviewing #{name}")
        review_group(name, path, opts, invoke)
      end

    lines = Enum.map(groups, &"#{&1.group} · #{&1.message}")
    %{directory: dir, groups: groups, message: Enum.join(["Reviews in #{dir}" | lines], "\n")}
  end

  defp batch_dir!(replay: dir), do: dir

  defp batch_dir!(opts) do
    Keyword.validate!(opts, [:provider, :live])
    dir = live_dir!(opts)
    unless opts[:provider] in ["amp", "claude"], do: Mix.raise(@moduledoc)

    File.mkdir_p!(Path.dirname(dir))
    File.mkdir!(dir)
    File.chmod!(dir, 0o700)
    dir
  end

  defp live_dir!(opts) do
    if String.trim(opts[:live] || "") == "",
      do: Mix.raise("Live reviews require --live NEW_DIR. Use --replay DIR for saved answers.")

    opts[:live]
  end

  defp review_group(name, path, opts, invoke) do
    target = Trials.target!(name)

    unless opts[:replay] do
      prompts = Question.prompts(target, provider: opts[:provider])
      # A failed or interrupted collection cannot leave the previous batch green.
      for member <- target.question,
          do: Score.save(Evidence.llm(member), %{group: name, status: :started})

      Trials.collect(prompts, path, invoke)
    end

    Map.put(Question.replay(target, path), :group, name)
  rescue
    e in [Mix.Error, ArgumentError, File.Error, JSON.DecodeError] ->
      %{group: name, error: true, message: Exception.message(e)}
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
    dir = live_dir!(opts)
    input = Question.prompts(target, opts)
    collect(input, dir)
  end

  defp run_target(%{question: _}, _, _), do: Mix.raise(@moduledoc)

  defp run_target(%{scenarios: [], tests: path}, _, _),
    do: Mix.raise("No acceptance tests in #{path}")

  defp run_target(target, [diagnose: true], [file]), do: Analysis.diagnose(target, file)

  defp run_target(target, [{mode, true}], [base, candidate]) when mode in [:compare, :validate],
    do: Analysis.compare(target, base, candidate, mode)

  defp run_target(target, [], []), do: run_target(target, [reference: true], [])

  defp run_target(target, [{key, _}] = opts, []) when key in [:live, :replay, :reference] do
    if key == :live, do: live_dir!(opts)
    Mix.Task.run("compile")
    results = Score.evaluate(target, :reference)
    unless Enum.all?(Map.values(results)), do: Mix.raise("Reference failed: #{inspect(results)}")

    execute(target, opts)
  end

  defp run_target(_, _, _), do: Mix.raise(@moduledoc)

  defp provider("amp"), do: &Trials.amp/2
  defp provider(_), do: &Trials.claude/2

  defp collect(prompts, dir) do
    Trials.collect(prompts, dir, provider(prompts["provider"]))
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
