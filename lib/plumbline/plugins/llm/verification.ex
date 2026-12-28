defmodule Plumbline.Plugins.LLM.Assertions do
  @moduledoc false
  @spec init(term()) :: {:ok, nil}
  def init(_), do: {:ok, nil}

  @spec handle_cast(term(), term()) :: {:noreply, term()}
  def handle_cast(
        {:test_finished,
         %{
           module: module,
           name: name,
           tags: tags,
           state: {:failed, [{:error, %ExUnit.AssertionError{} = e, trace}]}
         }},
        state
      ) do
    # Setup and on_exit failures carry the same tags as the test. Require its
    # own frame, including when the assertion runs in a helper.
    with true <- Enum.any?(trace, &match?({^module, ^name, 1, _}, &1)),
         line when is_integer(line) <- assertion_line(trace, tags.file) do
      row = Map.merge(%{name: to_string(name), line: line}, operands(e))
      IO.puts("\nPLUMBLINE_ASSERTION " <> JSON.encode!(row))
    end

    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  # The assertion inside a loop can be more precise than the test frame.
  defp assertion_line(trace, file) do
    Enum.find_value(trace, fn {_, _, _, location} ->
      if location[:file] && Path.expand(to_string(location[:file])) == file,
        do: location[:line]
    end)
  end

  # A mailbox assertion can contain unrelated messages. Keep only its location.
  defp operands(%{expr: :ex_unit_no_meaningful_value}), do: %{}

  defp operands(error) do
    %{
      assertion: Macro.to_string(error.expr),
      left: inspect(error.left, limit: 8),
      right: inspect(error.right, limit: 8)
    }
  end
end

defmodule Plumbline.Plugins.LLM.Verification do
  @moduledoc false
  alias Plumbline.{Config, Project, Ratchet}
  alias Plumbline.Plugins.LLM.{Assertions, Sandbox, Trials, Workspace}
  alias Plumbline.Plugins.Mix.Test.Events

  defp isolated(dir, files, sandbox, fun) do
    deps = Path.expand("deps")
    app = to_string(Mix.Project.config()[:app])
    siblings = Workspace.siblings()

    Trials.temporary(fn parent ->
      tmp = Workspace.project_path(File.cd!(parent, &File.cwd!/0), siblings)
      Workspace.copy(dir, tmp, files)
      if File.dir?(deps), do: File.ln_s!(deps, Path.join(tmp, "deps"))

      run = fn bin, args, environment ->
        env = build_env(deps, environment, [app | Map.keys(siblings)], sandbox != nil)
        execute(bin, args, env, sandbox, Map.values(siblings))
      end

      File.cd!(tmp, fn -> fun.(run) end)
    end)
  end

  defp build_env(deps, environment, local, sandbox?) do
    build = Path.expand(Path.join("_build", environment))

    unless File.dir?(build) do
      builds = Path.join(Path.dirname(deps), "_build")
      prepare_build(builds, environment, local, build, sandbox?)
    end

    [
      {"MIX_ENV", environment},
      {"HEX_OFFLINE", "1"},
      {"MIX_BUILD_PATH", build},
      {"MIX_DEPS_PATH", deps}
    ]
  end

  # Each Mix environment has its own dependency set. Never reuse project beams.
  defp prepare_build(builds, environment, [app | _] = local, build, sandbox?) do
    File.mkdir_p!(build <> "/lib")
    paths = Path.wildcard(Path.join([builds, environment, "lib", "*"]))

    for dep <- paths, name = Path.basename(dep), name not in ["plumbline" | local] do
      File.ln_s!(dep, Path.join(build <> "/lib", name))
    end

    # Dialyxir checks the dependency cache for changes before analysis.
    for cache <- Path.wildcard(Path.join([builds, environment, "dialyxir_*.plt*"])),
        File.lstat!(cache).type == :regular do
      File.cp!(cache, Path.join(build, Path.basename(cache)))
    end

    compiled = Path.join([builds, environment, "lib", "plumbline"])

    if (app != "plumbline" and File.dir?(compiled)) or (sandbox? and environment == "test") do
      source = if File.dir?(compiled), do: compiled, else: Application.app_dir(:plumbline)
      File.cp_r!(source, Path.join(build, "lib/plumbline"))
    end
  end

  defp execute(bin, args, env, sandbox, siblings) do
    args =
      if match?(["test" | _], args), do: args ++ ["--formatter", inspect(Assertions)], else: args

    if sandbox,
      do: Sandbox.verify(sandbox, bin, args, env, siblings),
      else: System.cmd(bin, args, env: env, stderr_to_stdout: true)
  end

  @spec focused(Path.t(), map(), map(), Path.t() | nil) :: map() | {:error, term()}
  def focused(dir, files, item, sandbox) do
    {text, exit} =
      isolated(dir, files, sandbox, fn run ->
        run.("mix", ["test", item.active | Events.args()], "test")
      end)

    with {:ok, [_ | _] = rows} <- Events.read(text),
         true <-
           Enum.all?(rows, &(&1["file"] == item.active and &1["outcome"] in ~w(passed failed))),
         [tags] <-
           for(
             row <- rows,
             row["tags"]["scenario"],
             do: Map.take(row["tags"], ~w(feature scenario))
           ),
         true <- tags == item.selection.tags do
      assertions =
        for "PLUMBLINE_ASSERTION " <> json <- String.split(text, "\n"), do: JSON.decode!(json)

      failed = for r <- rows, r["outcome"] == "failed", do: r["name"]

      if Enum.sort(failed) == Enum.sort(Enum.map(assertions, & &1["name"])) and
           exit == 0 == (failed == []) do
        %{cases: rows, errors: assertions, exit: exit}
      else
        {:error, %{failure: :unexpected_failure, locations: []}}
      end
    else
      _ when exit != 0 ->
        locations =
          Regex.scan(~r/\blib\/[a-zA-Z0-9_\/]+\.ex:\d+/, text)
          |> List.flatten()
          |> Enum.filter(&Map.has_key?(files, hd(String.split(&1, ":"))))
          |> Enum.uniq()
          |> Enum.take(5)

        {:error, %{failure: :no_test_evidence, locations: locations}}

      _ ->
        {:error, %{failure: :invalid_evidence, locations: []}}
    end
  end

  # Use the caller's normal Mix environments and complete project for a preview.
  # Only live runs execute proposed source, always in a disposable copy.
  @spec preview(map(), map(), list(), [String.t()]) :: map()
  def preview(standard, files, ids, trusted) do
    result =
      cond do
        not Enum.all?(standard.checks, &Config.local?(&1, trusted)) ->
          behavior_only(standard, ids)

        trusted == [] ->
          assess(standard, ids, trusted, &System.cmd/3)

        true ->
          fresh_assessment(&preview_command/3, ids, trusted, :preview)
      end

    Map.put(result, :tree, Workspace.tree(files))
  end

  defp preview_command(bin, args, environment) do
    System.cmd(bin, args, env: [{"MIX_ENV", environment}], stderr_to_stdout: true)
  end

  defp behavior_only(standard, ids) do
    focused = Config.focus!(standard, "behavior")
    report = assess(focused, ids, [], &System.cmd/3)

    omitted =
      for check <- standard.checks, not Map.has_key?(report.checks, check.id), do: check.id

    %{report | passed: nil, unassessed: omitted}
  end

  @spec full(Path.t(), map(), list(), Path.t() | nil, [String.t()]) :: map()
  def full(dir, files, ids, sandbox, trusted) do
    isolated(dir, files, sandbox, fn run ->
      result = assess_project(run, ids, trusted, sandbox)
      Map.put(result, :tree, Workspace.tree(files))
    end)
  end

  defp assess_project(run, ids, [], _) do
    assess(Config.load!(), ids, [], fn bin, args, opts -> run.(bin, args, environment(opts)) end)
  end

  defp assess_project(run, ids, trusted, sandbox) do
    fresh_assessment(run, ids, trusted, if(sandbox, do: :sandbox, else: :copy))
  end

  defp environment(opts) do
    List.keyfind(opts[:env], "MIX_ENV", 0, {nil, to_string(Mix.env())}) |> elem(1)
  end

  # Changing the working directory leaves modules loaded in the caller. Run
  # trusted providers and their commands in a VM built from this copy.
  @prefix "PLUMBLINE_VERIFICATION "
  @fields ~w(standard met gaps checks cases passed unassessed scope suite remaining)a
  @statuses Map.new(~w(met drift unknown skipped)a, &{to_string(&1), &1})

  defp fresh_assessment(run, ids, trusted, mode) do
    input = JSON.encode!([ids, trusted, mode])
    args = ["run", "--no-start", "-e", "#{inspect(__MODULE__)}.assess_local()", "--", input]
    {text, exit} = run.("mix", args, to_string(Mix.env()))

    with 0 <- exit,
         [json] <- for(@prefix <> line <- String.split(text, "\n"), do: line),
         {:ok, result} <- JSON.decode(json) do
      report = Map.new(@fields, &{&1, Map.fetch!(result, to_string(&1))})

      checks = Map.new(report.checks, fn {id, status} -> {id, Map.fetch!(@statuses, status)} end)
      %{report | checks: checks}
    else
      _ -> raise ArgumentError, "Missing assessment from the verification copy (exit #{exit})"
    end
  end

  @doc false
  @spec assess_local() :: :ok
  def assess_local do
    [input] = System.argv()
    [ids, trusted, mode] = JSON.decode!(input)
    report = assess(Config.load!(), ids, trusted, local_command(mode))
    IO.puts("\n" <> @prefix <> JSON.encode!(report))
  end

  defp local_command("preview"), do: &System.cmd/3

  defp local_command(mode) do
    deps = System.fetch_env!("MIX_DEPS_PATH")
    local = [to_string(Mix.Project.config()[:app]) | Map.keys(Workspace.siblings())]

    fn bin, args, opts ->
      env = build_env(deps, environment(opts), local, mode == "sandbox")
      System.cmd(bin, args, Keyword.put(opts, :env, env))
    end
  end

  defp assess(standard, ids, trusted, command) do
    unless Enum.all?(standard.checks, &Config.local?(&1, trusted)),
      do: raise(ArgumentError, "Spec climbs require local checks")

    report = Project.assess(standard: standard, command: command, env: Mix.env())
    test = Enum.find(report.results, &(&1.fact == "test"))
    cases = test && test.evidence[:cases]

    unless is_list(cases) and cases != [] and Enum.all?(cases, &Events.valid?/1),
      do: raise(ArgumentError, "Missing full ExUnit evidence")

    met = for r <- report.results, r[:review] != true, r.status == :met, do: r.id
    gaps = for r <- Plumbline.climb(report), r[:review] != true, r.id in ids, do: r.id

    %{
      standard: Ratchet.snapshot(standard, []),
      met: met,
      gaps: gaps,
      checks: Map.new(report.results, &{&1.id, &1.status}),
      cases: cases,
      passed: Plumbline.passed?(report),
      unassessed: [],
      scope: Enum.all?(ids, &(&1 in met)),
      suite: test.status == :met,
      remaining: for(r <- report.results, r[:review] != true, r.status != :met, do: r.id)
    }
  end

  # A matching tag elsewhere in the suite cannot stand in for the reviewed file.
  @spec reviewed!(map(), map()) :: map()
  def reviewed!(report, scenarios) do
    for {id, item} <- scenarios, id in report.met do
      matching =
        Enum.filter(
          report.cases,
          &(Map.take(&1["tags"], ~w(feature scenario)) == item.selection.tags)
        )

      active = item.active

      unless match?([%{"file" => ^active, "outcome" => "passed"}], matching) and
               Enum.all?(report.cases, &(&1["file"] != active or &1["outcome"] == "passed")),
             do: raise(ArgumentError, "Expected passing reviewed proof in #{active}")
    end

    report
  end

  @spec focus_errors(map(), map()) :: list()
  def focus_errors(before, %{exit: 0} = focus) do
    expected = Enum.map(before.cases, &identity/1)

    case expected -- identities(focus.cases) do
      [] -> []
      missing -> [%{missing: missing}]
    end
  end

  def focus_errors(_, focus), do: focus.errors

  defp identity(row), do: Map.take(row, ~w(file module name line parameters))

  @spec identities(list()) :: list()
  def identities(rows),
    do:
      for(
        r <- rows,
        r["outcome"] == "passed",
        do: identity(r)
      )

  @spec issues(map(), map(), String.t(), map()) :: list()
  def issues(base, head, target, focus) do
    lost = identities(base.cases) -- identities(head.cases)
    missing = identities(focus.cases) -- identities(head.cases)

    Enum.reject(
      [
        if(Ratchet.compare(base.standard, head.standard) != [] or base.standard != head.standard,
          do: :standard_changed
        ),
        if(lost != [], do: %{lost_cases: lost}),
        if(missing != [], do: %{missing: missing}),
        if(base.met -- head.met != [], do: %{lost_checks: base.met -- head.met}),
        if(target not in head.met, do: :unmet),
        if(not head.suite, do: :suite_failed)
      ],
      &is_nil/1
    )
  end
end
