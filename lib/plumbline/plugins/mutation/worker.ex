defmodule Plumbline.Plugins.Mutation.Worker do
  @moduledoc false
  alias Plumbline.Plugins.Mix.Test.Events
  alias Plumbline.Plugins.Mutation.{Compiler, Reach, Target, Workdir}

  @typep listener :: {pid(), [ExUnit.Test.t()], map()}
  @typep test_runner :: (Path.t() | [Path.t()] -> {ExUnit.suite_result(), [ExUnit.Test.t()]})
  @typep outcome :: map()

  @doc "Run one suite in a temporary copy of the project."
  @spec run([String.t()]) :: :ok
  def run([name, index, suite, dir]) do
    if suite == "lynx", do: System.put_env("LYNX_DEBUG", "lean")
    Code.compiler_options(debug_info: true, ignore_module_conflict: true)
    input = dir |> Path.join("plan.json") |> File.read!() |> JSON.decode!()
    # This process runs in a disposable VM. Never return to the real project.
    File.cd!(Path.join(dir, "project"))
    cwd = File.cwd!()
    spawn(fn -> watch_parent(dir) end)
    timer = spawn_link(fn -> watchdog(input["budget"]) end)
    started = System.monotonic_time(:millisecond)
    index = String.to_integer(index)
    plan = Target.worker!(name, index, input)
    result = measure(plan, index, suite, dir, &tests(&1, plan, timer))
    ^cwd = File.cwd!()

    timed = Map.put(result, :duration_ms, System.monotonic_time(:millisecond) - started)
    File.write!(Path.join(dir, "#{suite}.json"), JSON.encode!(timed))
  end

  # The task owns stdin. A broken pipe means that no parent can collect this result.
  defp watch_parent(dir) do
    case IO.binread(:stdio, :eof) do
      data when is_binary(data) ->
        watch_parent(dir)

      _ ->
        try do
          Workdir.remove(dir)
        after
          System.halt(1)
        end
    end
  end

  defp watchdog(ms) do
    receive do
      :progress -> watchdog(ms)
    after
      ms -> System.halt(124)
    end
  end

  @doc "Verify the loaded BEAM before and after running the selected cases."
  @spec measure(Target.t(), non_neg_integer(), String.t(), Path.t(), test_runner()) :: outcome()
  def measure(plan, index, suite, dir, run_tests) do
    {label, edit} = Enum.fetch!(plan.variants, index)
    {_, files} = List.keyfind(Target.suites(plan), suite, 0)

    case Compiler.prepare(plan, edit, suite, dir) do
      {:ok, manifest} ->
        beam = Compiler.verify!(manifest["beams"], dir, true)
        run = fn -> run_tests.(single_or_list(files)) end

        context = %{
          beam: beam,
          manifest: manifest,
          dir: dir,
          edit: edit,
          suite: suite,
          label: label
        }

        outcome(fn -> baseline_calls(plan, index, suite, run) end, plan, context)

      {:error, reason} ->
        %{status: "invalid", detail: reason, id: if(edit, do: edit.id, else: "baseline")}
    end
  end

  defp outcome(run, plan, %{edit: edit, suite: suite} = context) do
    case load(run, edit, suite, plan.modules) do
      {:load_error, detail} ->
        %{status: "load_error", detail: detail, beam: context.beam, id: edit.id}

      {result, extra} ->
        measured(result, extra, plan, context)
    end
  end

  # Test files run code at load time. A crash there in the changed modules is a
  # property of this mutant. Any other crash stays an infrastructure error.
  defp load(run, edit, suite, modules) do
    run.()
  rescue
    error ->
      if edit && suite != "lynx" && Enum.any?(__STACKTRACE__, &(elem(&1, 0) in modules)),
        do:
          {:load_error,
           Exception.format_banner(:error, error, __STACKTRACE__) |> String.slice(0, 300)},
        else: reraise(error, __STACKTRACE__)
  end

  defp measured({stats, tests}, extra, plan, context) do
    %{beam: beam, manifest: manifest, edit: edit, suite: suite, label: label} = context
    ^beam = Compiler.verify!(manifest["beams"], context.dir, false)
    result = classify(tests, stats, test_type(suite), label, plan.modules)
    partial = plan[:fail_fast] && result.status in ~w(detected proof_rejected)
    cases = tests |> Enum.map(&entry/1) |> Enum.sort_by(& &1.key)

    facts = %{
      beam: beam,
      total: stats.total,
      tests: cases,
      credit: if(partial, do: "partial", else: "exact"),
      id: if(edit, do: edit.id, else: "baseline"),
      dependencies: manifest["dependencies"]
    }

    result = result |> Map.merge(facts) |> Map.merge(extra)

    if translated?(suite, result.status),
      do: Map.put(result, :translation, translation!(tests, plan.modules)),
      else: result
  end

  defp single_or_list([file]), do: file
  defp single_or_list(files), do: files

  defp test_type("control"), do: "exunit"
  defp test_type(suite), do: suite

  defp baseline_calls(plan, 0, "exunit", run) do
    {result, calls} = Reach.measure(Enum.map(tl(plan.variants), &elem(&1, 1)), run)
    {result, %{reach: calls}}
  end

  defp baseline_calls(_, _, _, run), do: {run.(), %{}}

  defp translated?("lynx", status), do: status in ~w(passed survived proof_rejected)
  defp translated?(_, _), do: false

  defp entry(test) do
    row = Events.row(test)
    row = if only_timeouts?(failures([test])), do: %{row | outcome: :timeout}, else: row
    suffix = if row.parameters, do: ":#{row.parameters}", else: ""
    key = "#{row.module}:#{row.name}#{suffix}"

    requirements =
      for tag <- [:requirement, :obligation, :obligations],
          value <- List.wrap(test.tags[tag]),
          is_atom(value) or is_binary(value),
          do: to_string(value)

    scenario =
      if test.tags[:feature] && test.tags[:scenario],
        do: ["#{test.tags.feature} / #{test.tags.scenario}"],
        else: []

    Map.merge(row, %{key: key, requirements: Enum.uniq(requirements ++ scenario)})
  end

  defp tests(files, plan, timer) do
    Code.require_file("test/test_helper.exs")

    ExUnit.configure(
      autorun: false,
      formatters: [__MODULE__],
      listener: self(),
      watchdog: timer,
      seed: plan.seed,
      max_failures: if(plan.fail_fast, do: 1, else: :infinity)
    )

    if plan.timeout, do: ExUnit.configure(timeout: plan.timeout)

    modules =
      for file <- List.wrap(files),
          {mod, _} <- Code.require_file(file),
          function_exported?(mod, :__ex_unit__, 0),
          do: mod

    run_selected(plan, modules)
  end

  defp run_selected(plan, modules) do
    config = ExUnit.configuration()

    if plan.preferred,
      do:
        ExUnit.configure(
          exclude: [:test],
          include: [test: String.to_existing_atom(plan.preferred)]
        )

    {stats, tests} = run_suite([])
    ExUnit.configure(Keyword.take(config, [:include, :exclude]))

    cond do
      plan.fail_fast and only_timeouts?(failures(tests)) ->
        ExUnit.configure(max_failures: :infinity)
        run_suite(modules)

      plan.preferred && !plan[:control] && stats.failures == 0 ->
        run_suite(modules)

      plan.preferred ->
        selected = Enum.reject(tests, &match?({:excluded, _}, &1.state))
        {%{stats | total: length(selected)}, selected}

      true ->
        {stats, tests}
    end
  end

  defp run_suite(modules) do
    stats = ExUnit.run(modules)

    receive do
      {:results, tests} -> {stats, tests}
    after
      1_000 -> {stats, []}
    end
  end

  # Lynx.Case writes the translated modules here with LYNX_DEBUG=lean.
  defp translation!(tests, modules) do
    files =
      Enum.flat_map(modules, fn module ->
        files =
          for %{module: test, name: group} <- tests,
              dir = String.replace(to_string(group), ~r/[^\w.-]/, "-"),
              path =
                Path.join([
                  "tmp",
                  inspect(test),
                  dir,
                  String.replace(to_string(module), ".", "/") <> ".lean"
                ]),
              File.regular?(path),
              do: File.read!(path)

        if files == [], do: raise("Lynx did not translate #{inspect(module)}")
        files
      end)

    Target.digest(Enum.sort(files))
  end

  # ExUnit formatter. Use typed failures instead of matching the CLI exit code.
  @doc "Start the test event collector for one mutation suite."
  @spec init(keyword()) :: {:ok, listener()}
  def init(opts), do: {:ok, {opts[:listener], [], %{watchdog: opts[:watchdog]}}}

  @doc "Record completed cases and notify the worker when the suite ends."
  @spec handle_cast(term(), listener()) :: {:noreply, listener()}
  def handle_cast({:test_started, %ExUnit.Test{} = test}, {pid, tests, starts}) do
    {:noreply, {pid, tests, Map.put(starts, key(test), System.monotonic_time(:microsecond))}}
  end

  def handle_cast({:test_finished, %ExUnit.Test{} = test}, {pid, tests, starts}) do
    if starts[:watchdog], do: send(starts.watchdog, :progress)
    now = System.monotonic_time(:microsecond)
    {started, starts} = Map.pop(starts, key(test), now)
    timed = %{test | time: max(test.time, now - started)}
    {:noreply, {pid, [timed | tests], starts}}
  end

  def handle_cast({:suite_finished, _}, {pid, tests, _} = state) do
    send(pid, {:results, tests})
    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  defp key(test), do: {test.module, test.name, test.parameters}

  @doc "A timeout never receives credit. A proof failure is separate from runtime detection."
  @spec classify([ExUnit.Test.t()], ExUnit.suite_result(), String.t(), String.t(), [module()]) ::
          outcome()
  def classify(tests, stats, suite, label, modules \\ []) do
    failures = failures(tests)

    cond do
      not complete?(tests, stats, suite) or (stats.failures > 0 and failures == []) ->
        %{status: "infrastructure_error", detail: "empty, skipped, invalid or unexpected tests"}

      only_timeouts?(failures) ->
        %{status: "timeout"}

      failures == [] ->
        %{status: if(label == "baseline", do: "passed", else: "survived")}

      true ->
        failure_result(Enum.reject(failures, &timed_out?/1), suite, modules)
    end
  end

  defp failures(tests),
    do: for(%{state: {:failed, reasons}} <- tests, reason <- reasons, do: reason)

  defp timed_out?({:error, %ExUnit.TimeoutError{}, _}), do: true
  defp timed_out?(_), do: false
  defp only_timeouts?(reasons), do: reasons != [] and Enum.all?(reasons, &timed_out?/1)

  defp complete?(tests, stats, suite) do
    type = if suite == "lynx", do: :laws, else: :test

    tests != [] and length(tests) == stats.total and
      Enum.all?(tests, fn test ->
        test.tags.test_type == type and (is_nil(test.state) or match?({:failed, _}, test.state))
      end)
  end

  defp failure_result([{kind, error, stack} | _] = failures, suite, modules) do
    detail = Exception.format_banner(kind, error, stack) |> String.slice(0, 300)

    status =
      cond do
        not Enum.all?(failures, &detection?(&1, suite, modules)) -> "infrastructure_error"
        suite == "lynx" -> "proof_rejected"
        true -> "detected"
      end

    %{status: status, detail: detail}
  end

  defp detection?({:error, %ExUnit.AssertionError{message: message}, _}, suite, _),
    do: suite == "exunit" or (is_binary(message) and message =~ "proof for law ")

  defp detection?({_, _, stack}, "exunit", modules),
    do: Enum.any?(stack, fn {module, _, _, _} -> module in modules end)

  defp detection?(_, _, _), do: false
end
