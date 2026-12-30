defmodule Mix.Tasks.Plumbline do
  use Mix.Task

  alias Plumbline.{Assessment, Config, Evidence, Project, Recommendation, Standard}

  @usage "Usage: mix plumbline [--only CHECK | --from CHECK | --except CHECK...] [--agent] [--compact] [--no-progress] [--github OWNER/REPO] [--help | -h]"
  @shortdoc "Assess the current Mix project"
  @moduledoc """
  #{@usage}

  Run a fresh assessment in declaration order and save the full report for climb.
  The default checks compilation, formatting and tests.

    --only      Verify one configured check or plugin and its prerequisites.
    --from      Verify one check or plugin, every check that requires it, and
                their prerequisites.
    --except    Verify every check that --from with this selector would not.
                Repeat it to exclude several. To split CI, run one job per
                --from and one --except job with the same selectors.
    --agent     Print one JSON report with checks, evidence and gaps.
    --compact   Print JSON with the summary and gaps. Omit the full checks array.
    --no-progress  Suppress progress and timing on stderr.
    --github    Also read repository settings and default branch protection with gh.
    --help, -h  Show this help without running checks.

  Exit 0 when the assessment passes and 1 when it fails. Saved model reviews are informational.
  """

  @impl true
  def run(args), do: run(args, :assess, @moduledoc)

  @doc false
  def run(args, mode, help) do
    utf8_output()

    switches = [
      help: :boolean,
      agent: :boolean,
      compact: :boolean,
      progress: :boolean,
      github: :string,
      only: [:string, :keep],
      from: [:string, :keep],
      except: [:string, :keep]
    ]

    switches =
      if mode == :climb,
        do: [limit: :integer, fresh: :boolean, with_llm: :boolean] ++ switches,
        else: switches

    case OptionParser.parse(args, strict: switches, aliases: [h: :help], return_separator: true) do
      {opts, [], []} ->
        opts = validate!(opts)
        if opts[:help], do: IO.puts(help), else: execute(mode, opts)

      _ ->
        Mix.raise(hd(String.split(help, "\n")))
    end
  end

  defp validate!(opts) do
    if Keyword.get(opts, :limit, 1) < 1, do: Mix.raise("Expected a positive limit")

    for key <- [:only, :from],
        length(Keyword.get_values(opts, key)) > 1,
        do: Mix.raise("Pass --#{key} once")

    if Enum.count([:only, :from, :except], &Keyword.has_key?(opts, &1)) > 1,
      do: Mix.raise("Choose one of --only, --from and --except")

    if opts[:except],
      do: Keyword.put(opts, :except, Keyword.get_values(opts, :except)),
      else: opts
  end

  # A C or POSIX locale makes the VM write Latin-1, which corrupts marks and JSON.
  @doc false
  def utf8_output do
    for device <- [:standard_io, :standard_error], do: :io.setopts(device, encoding: :unicode)
    :ok
  end

  defp execute(mode, opts) do
    opts = Keyword.put_new(opts, :progress, true)
    passed? = report(&System.cmd/3, [mode: mode] ++ opts)
    if mode == :assess and not passed?, do: exit({:shutdown, 1})
  end

  @doc false
  def report(command, opts \\ []) do
    Mix.Project.get!()
    project = to_string(Mix.Project.config()[:app] || "umbrella")
    unless opts[:agent] || opts[:compact], do: Mix.shell().info("Plumbline · #{project}")

    standard = load_standard!(opts)

    full =
      if part = select(standard, opts) do
        assess(project, part, command, opts)
      else
        Evidence.report(
          standard,
          opts[:mode] == :climb and !opts[:fresh],
          fn ->
            assess(project, standard, command, opts)
          end,
          opts[:progress]
        )
      end

    report =
      if limit = opts[:limit], do: Map.update!(full, "gaps", &Enum.take(&1, limit)), else: full

    print(if(opts[:compact], do: Map.delete(report, "checks"), else: report), standard, opts)
    report["passed"]
  end

  # A selected part runs fresh and leaves the saved full report unchanged.
  defp select(standard, opts) do
    cond do
      selector = opts[:only] -> Config.focus!(standard, selector)
      selector = opts[:from] -> Config.from!(standard, selector)
      opts[:except] -> Config.except!(standard, opts[:except])
      true -> nil
    end
  end

  defp counts(rows) do
    Map.merge(
      %{total: length(rows), met: 0, drift: 0, unknown: 0, skipped: 0},
      Enum.frequencies_by(rows, & &1.status)
    )
  end

  defp load_standard!(opts) do
    standard =
      Keyword.get_lazy(opts, :standard, fn -> Config.load!(".plumbline.exs", opts[:github]) end)

    if opts[:with_llm] do
      selected = MapSet.new(standard.checks, & &1.fact)
      reviews = Config.standard!(standard.id, [:jido_llm])
      additions = Enum.reject(reviews.checks, &MapSet.member?(selected, &1.fact))
      Standard.validate!(%{standard | checks: standard.checks ++ additions})
    else
      standard
    end
  rescue
    e in ArgumentError -> Mix.raise(Exception.message(e))
  end

  defp print(report, standard, opts) do
    cond do
      opts[:agent] || opts[:compact] ->
        IO.puts(JSON.encode!(report))

      opts[:mode] == :climb ->
        print_gaps(report)

      true ->
        human(report, standard)
    end
  end

  defp print_gaps(%{"gaps" => [], "passed" => true}), do: Mix.shell().info("No gaps.")

  defp print_gaps(%{"gaps" => []}) do
    Mix.shell().info("Assessment failed. Inspect blocked_by with mix plumbline.climb --agent.")
  end

  defp print_gaps(report), do: Enum.each(report["gaps"], &print_gap/1)

  defp print_gap(%{"id" => id, "next_step" => step, "verify" => verify} = gap) do
    detail =
      if gap["finding_id"],
        do:
          "\n  Source #{inspect(gap["quote"])}\n  Claim #{inspect(gap["claim"])}" <>
            "\n  Rationale #{inspect(gap["rationale"])}" <> review_detail(gap),
        else: ""

    check =
      case gap["verification"] do
        "human" -> "\n  Human review required."
        "evidence" -> ""
        "inspection" -> "\n  Inspect references with #{Enum.join(verify, " ")}"
        _ -> "\n  Verify with #{Enum.join(verify, " ")}"
      end

    Mix.shell().info("#{id} · #{step}#{detail}#{check}")

    for other <- gap["related"] || [] do
      Mix.shell().info(
        "  Related #{other["fact"]} · #{other["finding_id"]} · #{other["finding_status"]} · #{inspect(other["claim"])}"
      )
    end
  end

  defp review_detail(%{"confirmation" => text}) when is_binary(text) and text != "",
    do: "\n  Independent check #{inspect(text)}"

  defp review_detail(gap), do: "\n  Reviewer suggestion #{inspect(gap["suggested_verification"])}"

  defp assess(project, standard, command, opts) do
    sources = Keyword.take(opts, [:github, :reader, :http_reader])
    progress = if opts[:progress], do: &progress/2

    assessment =
      Project.assess(
        [standard: standard, command: command, env: Mix.env(), progress: progress] ++ sources
      )

    checks = Enum.map(assessment.results, &result(&1, assessment.errors))
    {reviews, required} = Enum.split_with(checks, & &1[:review])
    stats = counts(required)

    %{
      "project" => project,
      "passed" => Assessment.passed?(assessment),
      "summary" => %{
        passed: stats.met,
        skipped: stats.skipped,
        total: stats.total
      },
      "breakdown" => %{required: stats, reviews: counts(reviews)},
      "checks" => checks,
      "gaps" => Recommendation.gaps(assessment, standard, opts[:github])
    }
  end

  defp progress(id, :start), do: IO.puts(:stderr, "Running #{id}")
  defp progress(id, {:running, seconds}), do: IO.puts(:stderr, "Running #{id} · #{seconds}s")
  defp progress(id, ms), do: IO.puts(:stderr, "Finished #{id} in #{ms} ms")

  defp result(%{blocked_by: _} = row, _errors), do: row

  defp result(row, errors) do
    result = Map.merge(Map.take(row.evidence, [:command, :output, :source]), row)

    result =
      if result[:command],
        do: Map.put(result, :exit_code, Map.get(row.evidence, :exit_code, row.actual)),
        else: result

    if error = errors[row.fact], do: Map.put(result, :error, error), else: result
  end

  defp percent(value) when is_float(value), do: "#{Float.floor(value, 2)}%"
  defp percent(value), do: "#{value}%"

  defp detail(%{unit: "percent", actual: value, rule: %{min: min}}) when is_number(value),
    do: " #{percent(value)} (minimum #{min}%)"

  defp detail(%{blocked_by: ids}), do: " (blocked by #{Enum.join(ids, ", ")})"

  defp detail(%{status: :skipped, skip: skip}),
    do: " (skipped on #{skip[:platform] || "this platform"}: #{skip.reason})"

  defp detail(%{status: :met}), do: ""
  defp detail(%{status: :unknown}), do: " (unknown)"
  defp detail(%{exit_code: code}), do: " (exit #{code})"
  defp detail(check), do: " (#{inspect(check.actual)})"

  defp default_label(check) do
    if check[:command], do: check[:source] || Enum.join(check.command, " "), else: check.fact
  end

  defp human(report, standard) do
    labels = Map.new(standard.checks, &{&1.id, &1.metadata[:label]})

    for check <- report["checks"] do
      label = labels[check.id] || default_label(check)
      label = if check[:review], do: "review · #{label}", else: label

      mark = %{met: "✓", drift: "✗", unknown: "?", skipped: "-"}[check.status]
      Mix.shell().info("  #{mark} #{label}#{detail(check)}")
      if check.status != :met and check[:output], do: Mix.shell().info(check.output)
    end

    errors =
      for %{status: :unknown, error: error} <- report["checks"],
          is_binary(error),
          uniq: true,
          do: error

    Enum.each(errors, &Mix.shell().info(&1))

    print_summary(report["passed"], report["summary"], report["breakdown"].reviews.total)
  end

  defp print_summary(passed?, summary, reviews) do
    if reviews > 0 do
      label = if reviews == 1, do: "review", else: "reviews"
      Mix.shell().info("#{reviews} informational #{label}")
    end

    if summary.total > 0 or reviews == 0 do
      verdict = if passed?, do: "PASS", else: "FAIL"

      Mix.shell().info(
        "#{verdict} · #{summary.passed}/#{summary.total} checks#{skipped(summary)}"
      )
    end
  end

  defp skipped(%{skipped: 0}), do: ""
  defp skipped(%{skipped: n}), do: " · #{n} skipped"
end
