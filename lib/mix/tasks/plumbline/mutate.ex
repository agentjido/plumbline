defmodule Mix.Tasks.Plumbline.Mutate do
  use Mix.Task
  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.Plugins.Mutation.{Counterexample, Job, Target}

  @shortdoc "Test single-expression mutations for a named target"
  @moduledoc """
  Usage: mix plumbline.mutate NAME [--list] [--only IDS]
  Select a target in test/plumbline/mutations/.
  Run `mix plumbline.mutate --spec NAME --counterexample FILE [--agent]`
  to check one scenario against a reviewed JSON replacement in a copy.
  This runs trusted code with your permissions. A survivor exits 1.
  Use --list to preview changes. --only m001,m002 selects IDs from that list.
  Use --contracts DIR to select a different target directory.
  Repeat --module, --test-path or --recompile to select sources and tests.
  Repeat --control FILE to compare survivors with independent tests without detection credit.
  --macros includes quoted code. --selective-recompile checks caller dependencies.
  --jobs defaults to one. --max-mutants-per-worker bounds each verification group.
  --seed defaults to zero. --timeout (test) and --max-runtime (job) use milliseconds.
  --checkpoint saves verified groups for --resume DIR. --out PATH saves JSON.
  --fail-fast gives partial credit. Use --prioritize PATH with a previous report.
  Focused and partial reports cannot replace a full assessment.
  """
  @switches [
    spec: :string,
    counterexample: :string,
    agent: :boolean,
    list: :boolean,
    only: :keep,
    module: :keep,
    test_path: :keep,
    control: :keep,
    contracts: :string,
    macros: :boolean,
    recompile: :keep,
    selective_recompile: :boolean,
    jobs: :integer,
    max_mutants_per_worker: :integer,
    timeout: :integer,
    max_runtime: :integer,
    seed: :integer,
    fail_fast: :boolean,
    prioritize: :string,
    checkpoint: :boolean,
    resume: :string,
    out: :string,
    help: :boolean
  ]

  @impl true
  def run(args) do
    CLI.utf8_output()
    {opts, targets, invalid} = OptionParser.parse(args, strict: @switches, aliases: [h: :help])

    case {opts[:help], targets, invalid} do
      {true, _, []} ->
        Mix.shell().info(@moduledoc)

      {_, [], []} ->
        unless opts[:spec] && opts[:counterexample], do: Mix.raise(@moduledoc)
        counterexample(opts)

      {_, [name], []} ->
        if Keyword.take(opts, [:spec, :counterexample, :agent]) != [], do: Mix.raise(@moduledoc)
        if run_target(name, nil, opts) == :unreviewed, do: exit({:shutdown, 1})
        :ok

      _ ->
        Mix.raise("Usage: mix plumbline.mutate NAME [--list] [--only IDS] [--help]")
    end
  end

  defp counterexample(opts) do
    Keyword.validate!(opts, [:spec, :counterexample, :agent])
    result = Counterexample.run!(opts[:spec], opts[:counterexample])
    message = "#{result.status} · #{result.scenario} · #{result.test}"
    if opts[:agent], do: IO.puts(JSON.encode!(result)), else: Mix.shell().info(message)
    if result.status != :detected, do: exit({:shutdown, 1})
  rescue
    e in [ArgumentError, File.Error, JSON.DecodeError] -> Mix.raise(Exception.message(e))
  end

  @doc false
  def run_target(name, execute, flags \\ []) do
    opts = Keyword.put(options!(flags), :started, System.monotonic_time(:millisecond))
    plan = name |> Target.load!(opts) |> select!(opts)

    if opts[:list] do
      for {site, edit} <- tl(plan.variants), do: Mix.shell().info("#{edit.id} #{site}")
      :ok
    else
      review = Job.run(plan, opts, execute)
      print_matrix(review.matrix)
      Enum.each(review.survivors, &Mix.shell().info(&1))
      print_reviews(plan, review.cases)
    end
  rescue
    e in [ArgumentError, File.Error, SyntaxError, TokenMissingError, MismatchedDelimiterError] ->
      Mix.raise(Exception.message(e))
  end

  defp options!(flags) do
    for key <- [:jobs, :timeout, :max_runtime, :max_mutants_per_worker, :seed],
        value = flags[key],
        value < if(key == :seed, do: 0, else: 1),
        do: raise(ArgumentError, "invalid #{key} #{value}")

    if flags[:prioritize] && !flags[:fail_fast],
      do: raise(ArgumentError, "--prioritize requires --fail-fast")

    Enum.reduce(
      [
        module: :modules,
        test_path: :exunit,
        control: :controls,
        recompile: :recompile,
        only: :only
      ],
      flags,
      fn {flag, key}, opts ->
        case Keyword.get_values(flags, flag) do
          [] -> opts
          values -> Keyword.put(opts, key, values)
        end
      end
    )
  end

  defp select!(plan, opts) do
    ids = Enum.flat_map(opts[:only] || [], &String.split(&1, ","))
    known = for {_, edit} <- tl(plan.variants), do: edit.id

    if ids -- known != [],
      do: raise(ArgumentError, "Unknown or duplicate mutation IDs #{inspect(ids -- known)}")

    variants =
      Enum.filter(plan.variants, fn {_, edit} -> is_nil(edit) or ids == [] or edit.id in ids end)

    focused = focused?(opts)
    if focused, do: validate_output!(opts[:out], plan.report)

    Map.merge(plan, %{
      variants: variants,
      all_variants: plan.variants,
      diagnostic: focused,
      fail_fast: opts[:fail_fast] || false
    })
  end

  defp focused?(opts) do
    opts[:fail_fast] == true or
      Keyword.take(opts, [
        :only,
        :modules,
        :contracts,
        :exunit,
        :controls,
        :macros,
        :recompile,
        :selective_recompile
      ]) != []
  end

  defp validate_output!(nil, _), do: :ok

  defp validate_output!(path, report) do
    if Path.expand(path) == Path.expand(report),
      do: raise(ArgumentError, "Focused runs cannot overwrite full evidence")
  end

  defp print_reviews(plan, cases) do
    missing =
      for %{review: nil} = row <- cases do
        %{
          site: row.site,
          suite: row.suite,
          decision:
            Map.get(%{"timeout" => "timeout", "load_error" => "load-error"}, row.status, ""),
          reason: ""
        }
      end

    if missing == [] do
      :ok
    else
      Mix.shell().info("Review each change in #{plan.reviews}")
      Mix.shell().info(JSON.encode!(missing))
      :unreviewed
    end
  end

  defp print_matrix(matrix) do
    for {suite, result} <- matrix do
      Mix.shell().info("#{suite} · #{inspect(result.summary)}")

      for {id, counts} <- result.requirements do
        Mix.shell().info("#{id} · detected #{counts.killed}, unique #{counts.unique}")
      end

      for row <- result.blind,
          !row.declared,
          do: Mix.shell().info("No unique detection · #{row.test}")
    end
  end
end
