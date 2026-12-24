defmodule Plumbline.Plugins.Mutation.Job do
  @moduledoc false
  alias Plumbline.{Command, Runner}
  alias Plumbline.Plugins.Mutation
  alias Plumbline.Plugins.Mutation.{Checkpoint, Matrix, Target, Workdir}

  @doc "Require a passing original before and after each bounded group of changes."
  @spec run(map(), keyword(), Runner.executor() | nil) :: map()
  def run(plan, opts, execute) do
    started = opts[:started] || now()
    deadline = started + Keyword.get(opts, :max_runtime, 3_600_000)
    cancel = :atomics.new(1, [])
    id = make_ref()
    System.trap_signal(:sigterm, id, fn -> :atomics.put(cancel, 1, 1) end)

    try do
      invoke = execute || (&command(&1, &2, &3, deadline, cancel))

      job =
        Map.merge(plan, %{
          invoke: invoke,
          deadline: deadline,
          cancel: cancel,
          seed: opts[:seed] || 0,
          jobs: opts[:jobs] || 1,
          timeout: opts[:timeout],
          fail_fast: opts[:fail_fast] || false,
          hints: Checkpoint.hints(opts[:prioritize], plan.name)
        })

      assess(job, opts, started)
    after
      System.untrap_signal(:sigterm, id)
    end
  end

  defp assess(plan, opts, started) do
    path = path(plan)

    if plan.diagnostic,
      do: Mix.shell().info("Focused run. Full assessment evidence is unchanged.")

    if plan.jobs > System.schedulers_online(),
      do: Mix.shell().info("More workers requested than online schedulers.")

    Checkpoint.write!(path, %{})
    Mix.shell().info("Progress in #{path}")
    original = baseline!(plan)
    {checkpoint, saved} = Checkpoint.open!(plan, original, opts)
    if checkpoint, do: Mix.shell().info("Checkpoint #{elem(checkpoint, 0)}")

    plan =
      Map.merge(plan, %{original: original, dependencies: original["exunit"]["dependencies"]})

    selections = tl(plan.variants)
    pending = Enum.reject(selections, fn {_, edit} -> Map.has_key?(saved, edit.id) end)
    plan = Map.put(plan, :preferred, controls(plan, pending))
    groups = Enum.chunk_every(pending, opts[:max_mutants_per_worker] || 50)
    total = length(selections)
    if pending == [], do: verify_original!(plan)

    rows =
      Enum.reduce(groups, saved, fn group, completed ->
        updated = run_group(group, plan, opts, completed, total, started)
        verify_original!(plan)
        seal(checkpoint, group, plan, updated)
        updated
      end)

    budget!(plan)

    unless Target.load!(plan.name, opts).fingerprint == plan.fingerprint,
      do: raise(ArgumentError, "Mutation inputs changed during the run. Rerun #{plan.name}.")

    budget!(plan)
    complete!(plan, report(plan, original, rows, true), opts[:out])
  end

  defp complete!(plan, data, out) do
    review = Mutation.review!(plan, data)
    publish(plan, Matrix.export(data, review), out)
    review
  rescue
    error in ArgumentError ->
      publish(plan, Map.put(data, "problems", [Exception.message(error)]), out)
      reraise error, __STACKTRACE__
  end

  defp publish(plan, data, out) do
    Checkpoint.write!(path(plan), data)
    if out, do: Checkpoint.write!(out, data)
    Mix.shell().info("Results in #{out || path(plan)}")
  end

  defp path(%{diagnostic: true} = plan), do: Path.rootname(plan.report) <> ".focused.json"
  defp path(plan), do: plan.report

  defp run_group(group, plan, opts, completed, total, started) do
    group
    |> execute(plan, opts[:jobs] || 1)
    |> Enum.reduce(completed, fn row, acc ->
      next = Map.put(acc, row["mutation"]["id"], row)
      Checkpoint.write!(path(plan), report(plan, plan.original, next, false))
      progress(next, total, started)
      next
    end)
  end

  defp seal(nil, _, _, _), do: :ok

  defp seal(checkpoint, group, plan, updated) do
    rows = for {_, edit} <- group, do: updated[edit.id]

    if Enum.all?(rows, &reusable?(plan, &1)) do
      current = %{plan | variants: [{"baseline", nil} | group]}
      Matrix.validate!(current, report(current, plan.original, updated, true))
      Checkpoint.save!(checkpoint, rows)
    end
  end

  defp reusable?(plan, row) do
    Enum.all?(plan.suites, fn {suite, _} ->
      row[suite]["status"] in ~w(survived detected proof_rejected load_error)
    end)
  end

  defp execute(group, plan, 1), do: Stream.map(group, &site(plan, &1))

  defp execute(group, plan, jobs) do
    group
    |> Task.async_stream(&attempt(plan, &1),
      max_concurrency: jobs,
      timeout: :infinity,
      ordered: false
    )
    |> Stream.map(fn
      {:ok, {:error, error, stack}} -> reraise error, stack
      {:ok, result} -> result
    end)
  end

  defp attempt(plan, variant) do
    site(plan, variant)
  rescue
    error ->
      :atomics.put(plan.cancel, 1, 1)
      {:error, error, __STACKTRACE__}
  end

  defp report(plan, original, rows, verified) do
    results = for {_, edit} <- tl(plan.variants), row = rows[edit.id], do: row

    %{
      "fingerprint" => plan.fingerprint,
      "results" => [original | results],
      "target" => plan.name,
      "plumbline" => to_string(Application.spec(:plumbline, :vsn)),
      "macros" => plan.macros,
      "recompile" => plan.callers,
      "seed" => plan.seed,
      "jobs" => plan.jobs,
      "modules" => Enum.map(plan.modules, &inspect/1),
      "files" => plan.sources,
      "controls" => plan.controls,
      "selective_recompile" => plan.selective,
      "fail_fast" => plan.fail_fast,
      "focused" => plan.diagnostic,
      "verified_original" => verified,
      "selection" => for({_, edit} <- tl(plan.variants), do: edit.id)
    }
  end

  defp progress(done, total, started) do
    count = map_size(done)

    if rem(count, 25) == 0 or count == total do
      elapsed = max(1, now() - started)

      Mix.shell().info(
        "#{count}/#{total} · #{Float.round(1000 * count / elapsed, 2)}/s · ETA #{ceil((total - count) * elapsed / count / 1000)}s"
      )
    end
  end

  defp baseline!(plan) do
    row = site(%{plan | fail_fast: false}, {"baseline", nil})

    for {key, _} <- Target.suites(plan) do
      unless row[key]["status"] == "passed" and match?([_ | _], row[key]["tests"]),
        do: raise(ArgumentError, "Unmodified baseline failed. #{inspect(row)}")
    end

    row
  end

  defp verify_original!(plan) do
    final = baseline!(plan)

    for {key, _} <- Target.suites(plan) do
      unless Matrix.baseline(final[key]) == Matrix.baseline(plan.original[key]),
        do: raise(ArgumentError, "Original #{key} code or cases changed after mutation.")
    end
  end

  defp site(plan, {site, edit}) do
    budget!(plan)

    Workdir.with_copy(fn dir ->
      initial = %{"site" => site, "mutation" => Matrix.metadata(edit)}

      row =
        Enum.reduce(plan.suites, initial, fn {key, _}, row ->
          Map.put(row, key, result(row["exunit"], plan, edit, key, dir))
        end)

      row =
        if Target.compare?(plan, row),
          do: Map.put(row, "control", result(row["exunit"], plan, edit, "control", dir)),
          else: row

      summary = for {key, _} <- Target.suites(plan), run = row[key], do: "#{key} #{run["status"]}"

      Mix.shell().info(
        "#{if edit, do: edit.id <> " ", else: ""}#{site} · #{Enum.join(summary, ", ")}"
      )

      row
    end)
  end

  # A test that fails alone on unmodified code cannot be used as a shortcut.
  defp controls(%{hints: hints}, _) when map_size(hints) == 0, do: %{}

  defp controls(plan, pending) do
    hints =
      for {_, edit} <- pending,
          test = Checkpoint.preferred(plan.hints, Matrix.metadata(edit), plan.original["exunit"]),
          into: %{},
          do: {edit.id, test}

    valid = for name <- Enum.uniq(Map.values(hints)), control_passes?(plan, name), do: name
    Map.filter(hints, fn {_, test} -> test in valid end)
  end

  defp control_passes?(plan, name) do
    control =
      Map.merge(plan, %{control: name, controls: [], suites: [hd(plan.suites)], fail_fast: false})

    run = site(control, {"baseline", nil})["exunit"]

    if run["status"] == "passed" and match?([%{"name" => ^name}], run["tests"]) do
      true
    else
      verify_original!(plan)
      false
    end
  end

  defp result(%{"status" => status} = run, _, _, _, _)
       when status in ~w(invalid timeout infrastructure_error) and not is_map_key(run, "beam"),
       do: run

  defp result(_, plan, edit, key, dir) do
    index = if edit, do: String.to_integer(String.trim_leading(edit.id, "m")), else: 0

    preferred =
      if edit && key == "exunit", do: plan.preferred[edit.id], else: plan[:control]

    input = %{
      budget: worker_budget(plan, edit, key),
      timeout: timeout(plan, edit, key),
      preferred: preferred,
      control: plan[:control],
      overrides: plan.overrides,
      mutation: Matrix.metadata(edit),
      dependencies: plan[:dependencies],
      seed: plan.seed,
      fail_fast: plan.fail_fast and key != "control"
    }

    File.write!(Path.join(dir, "plan.json"), JSON.encode!(input))
    code = "Plumbline.Plugins.Mutation.Worker.run(System.argv())"
    cmd = Command.mix(["run", "-e", code, "--", plan.name, to_string(index), key, dir], :test)
    [{_, result}] = Runner.run([{key, cmd}], :test, plan.invoke)

    output(result, Path.join(dir, key <> ".json"))
    |> Map.put("timeout_ms", input.timeout)
  end

  defp worker_budget(plan, nil, _), do: budget!(plan)

  defp worker_budget(plan, edit, key) do
    original = plan.original[key]
    estimated = original["duration_ms"] || 0
    min(budget!(plan), 5_000 + 10 * estimated + timeout(plan, edit, key))
  end

  defp timeout(plan, nil, _), do: plan.timeout
  defp timeout(%{timeout: timeout}, _, _) when is_integer(timeout), do: timeout

  defp timeout(plan, _, key) do
    slowest = plan.original[key]["tests"] |> Enum.map(& &1["time_us"]) |> Enum.max()
    max(1_000, ceil(5 * slowest / 1000))
  end

  defp output(run, file) do
    with 0 <- run.exit_code,
         {:ok, json} <- File.read(file),
         {:ok, result} when is_map(result) <- JSON.decode(json) do
      result
    else
      _ when run.exit_code == 124 or run.error == :timeout ->
        %{"status" => "timeout"}

      _ ->
        %{"status" => "infrastructure_error", "detail" => String.slice(run.output, -600..-1//1)}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp budget!(plan) do
    remaining = plan.deadline - now()

    if remaining <= 0 or :atomics.get(plan.cancel, 1) == 1,
      do:
        raise(ArgumentError, "Mutation job cancelled or timed out. Partial results cannot pass.")

    remaining
  end

  # Own the child port so cancellation also stops a blocked compiler or test VM.
  defp command(executable, args, opts, deadline, cancel) do
    env = for {key, value} <- opts[:env], do: {String.to_charlist(key), String.to_charlist(value)}

    port =
      Port.open(
        {:spawn_executable, System.find_executable(executable)},
        [:binary, :exit_status, :stderr_to_stdout, args: args, env: env]
      )

    collect(port, deadline, cancel, "")
  end

  defp collect(port, deadline, cancel, text) do
    if now() >= deadline or :atomics.get(cancel, 1) == 1 do
      case Port.info(port, :os_pid) do
        {:os_pid, pid} -> System.cmd("kill", ["-KILL", to_string(pid)])
        nil -> :ok
      end

      {text, 124}
    else
      receive do
        {^port, {:data, bytes}} ->
          collect(port, deadline, cancel, String.slice(text <> bytes, -2_000..-1//1))

        {^port, {:exit_status, code}} ->
          {text, code}
      after
        100 -> collect(port, deadline, cancel, text)
      end
    end
  end
end
