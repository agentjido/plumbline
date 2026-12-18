defmodule Plumbline.Plugins.Practice do
  @moduledoc "Plan independent checks and match their requirements to package files and test results."
  @behaviour Plumbline.Plugin

  alias Plumbline.API
  alias Plumbline.Behavior
  alias Plumbline.Behavior.{Boundaries, Scenarios}
  alias Plumbline.Contract.{Context, Execution, Observation, Spec}
  alias Plumbline.Digest
  alias Plumbline.Plugins.Inventory
  alias Plumbline.Plugins.{Obligations, PackageRules, TestEvidence}
  alias Plumbline.Standards

  @test_env [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}]
  @result_key "PLUMBLINE_BEHAVIOR_RUN"

  @hints %{
    api:
      "Review the public_api diff in test/plumbline. Restore missing contracts or declarations.",
    examples:
      "Add a passing @tag :example test under each numbered lesson or its test/examples mirror.",
    usage_rules:
      "Add a title and a populated section to usage-rules.md and include it in mix.exs package files.",
    components:
      "List each required name once in components.md with ownership text and a local Markdown page.",
    obligations:
      "Check the declarations, obligation IDs and scenario tags against the executed tests.",
    performance:
      "Run separate @tag :load and @tag :bench tests under test/perf. Check their workload and limits."
  }

  @doc "Use configured requirements directly for a focused practice check."
  @impl true
  @spec focused(atom(), Spec.t() | nil, boolean()) :: :ok
  def focused(key, spec, agent) do
    required = if spec, do: Map.get(spec.settings, :required, []), else: []
    execute(key, required, agent)
  end

  @doc "Plan opt-in practices. The presence of contract files always activates API checks."
  @spec entries([Plumbline.Plan.selection()], Context.t()) :: Plumbline.Plan.t()
  def entries(selections, context) do
    Enum.flat_map(selections, fn
      {:api, _, nil, _} ->
        contracts()

      {:obligations, _, nil, _} ->
        declarations(context)

      {_, _, nil, _} ->
        []

      {key, reason, opts, _} ->
        {:ok, spec} = plan(context, [step: key] ++ opts)
        [{key, reason, spec}]
    end)
  end

  defp declarations(context) do
    native = Behavior.active?()

    if native or Inventory.contracts?() do
      {:ok, spec} = plan(context, step: :obligations)

      source =
        cond do
          Behavior.covers() != [] -> "test/contracts/features/**/*.feature"
          Behavior.features?() -> "test/plumbline/behavior/**/*.feature"
          native -> "test/plumbline/standard.exs"
          true -> "test/contracts"
        end

      [{:obligations, source, spec}]
    else
      []
    end
  end

  defp contracts do
    paths = for {path, _} <- API.files(), do: path

    if paths == [] do
      []
    else
      spec = %Spec{
        args: ["plumbline.api.check" | paths],
        description: "public API contracts",
        env: @test_env
      }

      [{:api, "test/plumbline", spec}]
    end
  end

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    spec = Spec.command(check(opts))
    env = if opts[:step] == :api, do: @test_env, else: []
    inputs = if opts[:step] == :components, do: Inventory.pages(), else: :project
    settings = settings(Map.new(opts))

    result_file =
      if opts[:step] == :obligations and scenarios?(settings.scope) do
        {@result_key, :required}
      end

    {:ok,
     %{
       spec
       | inputs: inputs,
         env: env,
         settings: settings,
         result_file: result_file
     }}
  end

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(%{result_file: nil}, _), do: {:ok, %Observation{}}

  def decode(spec, %{result_file: data, exit_code: code}) do
    with {:ok, %{"findings" => issues, "metrics" => metrics, "cases" => cases}} <-
           JSON.decode(data),
         true <-
           Observation.valid?(%{
             id: "obligations",
             exit_code: code,
             metrics: metrics,
             findings: issues
           }),
         true <- Scenarios.valid?(spec.settings.scope, cases, code, metrics),
         true <- code != 0 or issues == [] do
      gaps = for row <- cases, row["status"] != "pass", into: %{}, do: {row["id"], row}

      findings = for issue <- issues, do: finding(issue, gaps, spec.settings.scope.conflicts)

      {:ok, %Observation{metrics: metrics, findings: findings, cases: cases}}
    else
      _ -> {:error, "Invalid behavior results."}
    end
  end

  defp finding(%{"message" => message} = issue, gaps, conflicts) do
    id = issue["id"]

    cond do
      id in conflicts ->
        %{
          id: id,
          message: message,
          repair: "Restore #{id}. #{message}. Request maintainer review to change scope."
        }

      match?(%{"must_not" => _, "status" => "fail"}, gaps[id]) ->
        %{
          id: id,
          message: message,
          repair: "Restore the negative guarantee for #{message}. Keep the approved proof."
        }

      gaps[id] ->
        %{id: id, message: message, repair: repair(message)}

      true ->
        %{message: message, repair: repair(message)}
    end
  end

  defp repair("missing passing test " <> id),
    do: "Behavior · Add a passing ExUnit test for #{id}. Run mix plumbline --only obligations."

  defp repair("duplicate tests for " <> id),
    do: "Behavior · Bind exactly one ExUnit test to #{id}. Run mix plumbline --only obligations."

  defp repair(message),
    do: "Behavior · Check #{message}. Run mix plumbline --only obligations."

  defp settings(%{step: :obligations} = settings) do
    scope = Obligations.resolve(Map.get(settings, :required, []))

    contracts = Path.wildcard("test/contracts/**/*{.obligations.md,_test.exs}")
    files = Enum.uniq(contracts ++ Behavior.covers() ++ scope.additional)
    Map.merge(settings, %{scope: scope, contracts: Digest.files(files)})
  end

  defp settings(settings), do: settings

  @impl true
  @spec check() :: no_return()
  def check, do: Mix.raise("Select a step in .plumbline.exs.")

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    {key, rest} = Keyword.pop!(opts, :step)
    title = Keyword.fetch!(Standards.practices(), key)
    allowed = if key in [:api, :components, :obligations], do: [required: []], else: []
    ids = Keyword.get(Keyword.validate!(rest, allowed), :required, [])

    unless Inventory.names?(ids) do
      Mix.raise("Expected required names for #{key} in .plumbline.exs.")
    end

    {["plumbline.step", to_string(key), JSON.encode!(Enum.sort(Enum.uniq(ids)))], title}
  end

  @doc "Resolve a step by its stable name without converting user input to atoms."
  @spec resolve(String.t()) :: atom()
  def resolve(name) do
    Enum.find(Keyword.keys(Standards.practices()), &(to_string(&1) == name)) ||
      Mix.raise(
        "Unknown step #{name}. Choose api, examples, usage_rules, components, obligations or performance."
      )
  end

  @doc "Run an independent step and show its static or test evidence."
  @spec execute(atom(), [String.t()], boolean()) :: :ok
  def execute(key, ids, agent) do
    result =
      if key == :obligations and not agent do
        {result, issues} = obligations(ids, &System.cmd/3)
        save_behavior(result, issues)
        result
      else
        run(key, ids)
      end

    if agent do
      IO.puts(JSON.encode!(result))
    else
      title = "#{key} #{result.status} · #{result_detail(result)}"
      lines = [title | feature_summary(result)] ++ result.findings ++ List.wrap(result.hint)
      Mix.shell().info(Enum.join(lines, "\n"))
    end

    if result.status == :fail, do: Mix.raise("#{key} failed", exit_status: 1)
    :ok
  end

  defp save_behavior(result, issues) do
    if path = System.get_env(@result_key) do
      metrics =
        Map.take(result, [:tests, :obligations, :proofs, :boundary_checks, :boundary_violations])

      cases =
        for row <- Map.get(result, :scenarios, []),
            do:
              Map.take(
                row,
                ~w(id obligation scenario status feature feature_file file line boundary test_id primary_status additional must_not reason)
              )

      count = Enum.sum_by(cases, &length(Map.get(&1, "additional", [])))
      metrics = if count > 0, do: Map.put(metrics, :additional_tests, count), else: metrics

      File.write!(
        path,
        JSON.encode!(%{metrics: metrics, findings: issues, cases: cases})
      )
    end
  end

  defp feature_summary(result) do
    for [first | _] = rows <- Enum.chunk_by(Map.get(result, :scenarios, []), & &1["obligation"]) do
      passed = Enum.count(rows, &(&1["status"] == "pass"))

      "#{first["obligation"]} · #{passed}/#{count(length(rows), "scenario")} passed · #{first["feature"]}"
    end
  end

  defp result_detail(%{proofs: proofs, obligations: obligations, tests: tests}) do
    "#{tests} tests · #{count(proofs, "passing proof")} · #{count(obligations, "obligation")}"
  end

  defp result_detail(%{step: step}) when step in ["components", "usage_rules"], do: "static"
  defp result_detail(result), do: "#{result.tests} tests"

  defp count(1, unit), do: "1 #{unit}"
  defp count(number, unit), do: "#{number} #{unit}s"

  @doc "Check one step and return sorted diagnostics plus its executed test count."
  @spec run(atom(), [String.t()], function()) :: map()
  def run(key, ids, command \\ &System.cmd/3)

  def run(:api, ids, command), do: run_api(nil, ids, command)

  def run(:obligations, ids, command), do: elem(obligations(ids, command), 0)

  def run(key, ids, command), do: result(key, assess(key, ids, command))

  defp obligations(ids, command) do
    scope = Obligations.resolve(ids)
    evidence = TestEvidence.measure(:obligation_tests, scope, command)

    errors = if evidence.status == :error, do: scope.issues, else: []

    issues =
      (errors ++ evidence.findings)
      |> Enum.map(fn
        %{message: _} = issue -> Map.take(issue, [:id, :message])
        text -> %{message: text}
      end)
      |> Enum.uniq_by(& &1.message)
      |> Enum.sort_by(& &1.message)

    result =
      result(
        :obligations,
        {Enum.map(issues, & &1.message), Map.get(evidence.metrics, :executed, 0)}
      )
      |> Map.put(:obligations, length(Obligations.ids(scope)))
      |> Map.put(:proofs, Enum.count(evidence.cases, &(&1["status"] == "pass")))
      |> Map.merge(Boundaries.metrics(scope))
      |> attach_scenarios(scope, evidence)

    {result, issues}
  end

  defp attach_scenarios(result, scope, evidence) do
    if scenarios?(scope) do
      Map.put(result, :scenarios, Scenarios.rows(scope, evidence))
    else
      result
    end
  end

  defp scenarios?(scope),
    do:
      scope.exclusions != [] or Enum.any?(scope.requirements, & &1.cases) or Behavior.features?()

  @doc "Require a passing contract in each planned file and for each required module."
  @spec run_api([String.t()] | nil, [String.t()], function()) :: map()
  def run_api(planned, ids, command) do
    case API.discover() do
      {files, []} ->
        paths = planned || Enum.map(files, &elem(&1, 0))
        required = Enum.map(paths, &{:file, &1}) ++ Enum.map(ids, &{:module, &1})
        selection = {paths, ["plumbline_api"], required, []}
        result(:api, run_tests(:api, selection, command))

      {_, errors} ->
        result(:api, {errors, 0})
    end
  end

  defp result(key, {issues, count}) do
    %{
      step: to_string(key),
      status: if(issues == [], do: :pass, else: :fail),
      hint: if(issues != [], do: Map.fetch!(@hints, key)),
      findings: Enum.sort(Enum.uniq(issues)),
      tests: count
    }
  end

  defp assess(:components, ids, _), do: {Inventory.components(ids), 0}

  defp assess(:usage_rules, _, _) do
    files = Mix.Project.config()[:package][:files]
    missing = if files, do: [], else: ["mix.exs declare package files including usage-rules.md"]
    {missing ++ Inventory.usage(files), 0}
  end

  defp assess(key, ids, command), do: run_tests(key, selection(key, ids), command)

  defp run_tests(key, {paths, tags, required, problems}, command) do
    if paths == [] or required == [] do
      missing = Enum.map(required, &missing_test/1)
      {["#{key} no matching inputs" | problems ++ missing], 0}
    else
      args =
        ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents"] ++
          Enum.flat_map(tags, &["--only", &1]) ++ paths

      {output, exit_code} = command.("mix", args, env: @test_env, stderr_to_stdout: true)

      {findings, count} = evaluate(key, required, tags, output, exit_code)
      {problems ++ findings, count}
    end
  end

  defp evaluate(key, required, tags, output, exit_code) do
    rows = for "PLUMBLINE_TEST " <> json <- String.split(output, "\n"), do: JSON.decode!(json)

    failures =
      for row <- rows,
          row["status"] != "pass",
          do: "#{row["file"]}:#{row["line"]} #{row["status"]} #{row["name"]}"

    diffs = for %{"diff" => diff} <- rows, is_binary(diff), do: diff
    passed = Enum.filter(rows, &(&1["status"] == "pass"))

    gaps =
      for item <- required,
          not Enum.any?(passed, &matches?(key, item, &1)),
          do: missing_test(item)

    errors =
      if exit_code != 0 or failures != [],
        do: ["inspect mix test " <> Enum.map_join(tags, " ", &("--only " <> &1))],
        else: []

    missing_suite =
      if key == :api and rows == [],
        do: ["No API test result. Check the project's test alias."],
        else: []

    {missing_suite ++ errors ++ failures ++ diffs ++ gaps, length(rows)}
  end

  defp selection(:examples, _) do
    {names, roots} = Enum.unzip(PackageRules.lessons())
    {List.flatten(roots), ["example"], names, []}
  end

  defp selection(:performance, _) do
    paths = if File.dir?("test/perf"), do: ["test/perf"], else: []
    {paths, ["load", "bench"], ["load", "bench"], []}
  end

  defp missing_test({_, id}), do: missing_test(id)
  defp missing_test(id), do: "missing passing test #{id}"

  defp matches?(:api, {:file, path}, row),
    do: is_binary(row["api_module"]) and row["file"] == path

  defp matches?(:api, {:module, id}, row), do: row["api_module"] == id

  defp matches?(:examples, dir, row),
    do: String.starts_with?(row["file"], [dir <> "/", "test/" <> dir <> "/"])

  defp matches?(:performance, tag, row), do: row[tag] == true and row["load"] != row["bench"]
end
