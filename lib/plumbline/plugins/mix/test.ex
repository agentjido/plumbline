defmodule Plumbline.Plugins.Mix.Test do
  @moduledoc "Run the project test suite in the test environment."
  @behaviour Plumbline.Plugin

  alias Plumbline.{Check, Command, Execution, Prompt, Runner}
  alias Plumbline.Plugins.{Behavior, TestEvidence, TestSuite}
  alias Plumbline.Plugins.Mix.Test.{Coverage, Events}
  alias Plumbline.Plugins.TestEvidence.Isolation

  @add_contract "Add a named requirement with Plumbline.BehaviorCase or a Gherkin scenario and its test."

  @impl true
  def check, do: Check.new!("test", "test", equals: 0)

  @impl true
  def command, do: Command.mix(["test" | Events.args()], :test)

  @impl true
  def recommend(%{fact: "coverage", status: :drift, actual: value, target: %{min: min}} = row) do
    percent = if is_float(value), do: Float.floor(value, 2), else: value
    step = "Raise line coverage from #{percent}% to at least #{min}%."

    case row[:evidence] do
      %{files: [file | _], covered: hits, total: total} ->
        extra = ceil(min * total / 100) - hits
        ranges = file["ranges"] |> Enum.take(3) |> Enum.join(", ")

        "#{step} Cover #{extra} more #{if extra == 1, do: "line", else: "lines"}. Start at #{file["file"]} lines #{ranges}."

      _ ->
        step
    end
  end

  def recommend(%{fact: "coverage", error: nil}),
    do: "Check that mix test --cover produces line counts."

  def recommend(%{fact: "test", status: :unknown, error: nil, evidence: %{cases: cases}}) do
    case Enum.find(cases, &(&1["outcome"] == "invalid")) do
      nil -> "Check ExUnit filters and setup. Run at least one test."
      row -> "Check the setup for the invalid test at #{row["file"]}:#{row["line"]}."
    end
  end

  def recommend(%{fact: "test", status: :drift, evidence: %{cases: cases}}) do
    case Enum.find(cases, &(&1["outcome"] == "failed")) do
      nil -> "Run mix test and check why the command failed."
      row -> "Run mix test and fix the failed tests. Start at #{row["file"]}:#{row["line"]}."
    end
  end

  def recommend(%{fact: "behavior.contracts", status: :drift}),
    do: {@add_contract, ~w(mix plumbline --only behavior)}

  def recommend(%{fact: "behavior.unverified", evidence: %{cases: [row | _]}}),
    do: "Check the #{row["outcome"]} contract at #{row["file"]}:#{row["line"]}."

  def recommend(%{status: :drift, evidence: %{selection: _} = evidence}),
    do: TestSuite.step(evidence)

  def recommend(%{fact: "test_isolation"} = row), do: TestEvidence.recommend(row)

  def recommend(_), do: nil

  @impl true
  def prompt(%{fact: "coverage", status: :drift, target: %{min: _}} = row) do
    priority = if row.required, do: "requirement", else: "advisory goal"

    Prompt.gap(
      row,
      "#{recommend(row)} Meet this #{priority} by testing uncovered behavior with meaningful assertions. " <>
        "Use an input that exposes a wrong result. Keep thresholds and exclusions unchanged. " <>
        "Run `#{Enum.join(row.verify, " ")}` and report the new coverage."
    )
  end

  def prompt(%{fact: "behavior.contracts", status: :drift} = row) do
    Prompt.gap(
      row,
      "#{@add_contract} Start with a written rule. Assert an observable outcome. " <>
        "Verify with `#{Enum.join(row.verify, " ")}`."
    )
  end

  def prompt(%{fact: "behavior." <> _, status: :drift} = row) do
    Prompt.gap(
      row,
      "Trace #{row.id} from the written rule to the scenario and assertion. " <>
        "If the assertion misses the rule, report a counterexample for review. " <>
        "If the implementation violates the rule, fix the implementation. " <>
        "Run `#{Enum.join(row.verify, " ")}` and report the result."
    )
  end

  def prompt(_), do: nil

  @doc "Measure line coverage in the same run as the test check."
  @spec coverage(number()) :: Plumbline.Check.t()
  def coverage(minimum) do
    check = Check.new!(:required, "coverage", min: minimum, unit: "percent", requires: ["test"])
    %{check | metadata: %{provider: {__MODULE__, []}}}
  end

  @impl true
  def observe(keys, opts) do
    cover? = "coverage" in keys
    cmd = invocation(cover?, opts[:standard].checks, "test_isolation" in keys)
    [{"test", run}] = Runner.run([{"test", cmd}], :test, opts[:command])

    evidence =
      Execution.evidence(%{run | output: Events.clean(run.output)})
      |> Map.put(:exit_code, run.exit_code)

    evidence = if cover?, do: Map.put(evidence, :source, "mix test --cover"), else: evidence

    case run.error || Events.read(run.output) do
      {:ok, cases} ->
        info =
          Map.merge(evidence, %{
            cases: cases,
            outcomes: Enum.frequencies_by(cases, & &1["outcome"])
          })

        verdict = verdict(info.outcomes, run.exit_code)
        keys = if verdict == 0, do: keys, else: ["test"]

        checks =
          for %{metadata: %{selection: _}} = check <- opts[:standard].checks,
              into: %{},
              do: {check.fact, check}

        keys
        |> Enum.map(fn
          "test" ->
            {%{"test" => verdict}, evidence: %{"test" => info}}

          "test_isolation" ->
            Isolation.measure(run.output, cases)

          "coverage" ->
            coverage_reading(run.output)

          key when key in ["behavior.contracts", "behavior.unverified"] ->
            Behavior.measure(key, cases, checks)

          key ->
            TestSuite.measure(checks[key], cases)
        end)
        |> Plumbline.Plugin.combine()

      error ->
        reason =
          case error do
            {:error, message} -> message
            reason -> reason
          end

        {%{}, errors: %{"test" => reason}, evidence: %{"test" => evidence}}
    end
  end

  defp coverage_reading(output) do
    {percent, info} = Coverage.reading(output)

    {%{"coverage" => percent},
     evidence: %{"coverage" => Map.put(info, :source, "mix test --cover")}}
  end

  @doc false
  @spec selection_args([Plumbline.Check.t()]) :: [String.t()]
  def selection_args(checks) do
    checks = Enum.reject(checks, & &1.metadata[:skip])

    extra =
      for %{metadata: %{selection: %{files: files}}} <- checks,
          file <- files,
          String.starts_with?(file, "examples/"),
          uniq: true,
          do: file

    paths = if extra == [], do: [], else: (Mix.Project.config()[:test_paths] || ["test"]) ++ extra

    tags =
      for %{metadata: %{selection: %{include: names}}} <- checks,
          tag <- names,
          uniq: true,
          do: tag

    Enum.flat_map(tags, &["--include", &1]) ++ paths
  end

  defp invocation(cover?, checks, isolation?) do
    args = Enum.find_value(checks, & &1.metadata[:test_args]) || selection_args(checks)
    args = if isolation?, do: ["--formatter", inspect(Isolation) | args], else: args
    forward = if args == [], do: [], else: ["--" | args]

    if cover?,
      do:
        Command.mix(["run", "--no-start", "-e", "#{inspect(Coverage)}.run()"] ++ forward, :test),
      else: Command.mix(command().args ++ args, :test)
  end

  defp verdict(outcomes, code) do
    cond do
      is_map_key(outcomes, "failed") -> max(code, 1)
      is_map_key(outcomes, "invalid") or not is_map_key(outcomes, "passed") -> nil
      true -> code
    end
  end
end
