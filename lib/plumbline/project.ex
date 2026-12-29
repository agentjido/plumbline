defmodule Plumbline.Project do
  @moduledoc """
  Build standards from plugin modules, checks and other standards.
  Run checks in order and share each reading. Pass `:github` with "owner/repo" to include repository settings.

      alias Plumbline.{Project, Standard}
      alias Plumbline.Plugins.Mix.{Compile, Format, Test}

      build = Project.standard!("build", [Compile, Format])
      suite = Project.standard!("suite", [Test])
      release = Standard.new!("release", [build, suite])
      Project.assess(standard: release)

  A named plugin takes precedence over the built-in provider for its fact.
  An explicit `:plugins` list must agree with the selected providers.
  With no explicit standard, the project runs every supplied plugin in order.
  """
  alias Plumbline.{Assessment, Config, Execution, Plugin, Result, Runner, Standard}
  alias Plumbline.Plugins.GitHub.Repository
  alias Plumbline.Plugins.Mix.{Compile, Format, Test, UnusedDeps, Xref}

  @plugins [Compile, Format, UnusedDeps, Xref, Test]

  @doc "Resolve plugin declarations without running commands. Return an ordinary Core standard."
  defdelegate standard!(id, declarations), to: Config

  @doc "Resolve all providers before collecting any evidence."
  @spec assess(keyword()) :: Assessment.t()
  def assess(opts \\ []) do
    opts =
      Keyword.validate!(opts, [
        :standard,
        :env,
        :plugins,
        :github,
        :reader,
        :http_reader,
        :progress,
        command: &System.cmd/3
      ])

    defaults = if opts[:github], do: List.insert_at(@plugins, -1, Repository), else: @plugins
    checks = Enum.flat_map(Keyword.get(opts, :plugins, defaults), &Config.bind/1)
    providers = providers!(checks)

    standard =
      Keyword.get_lazy(opts, :standard, fn ->
        if opts[:plugins],
          do: Standard.new!("project", checks),
          else: Config.load!(".plumbline.exs", opts[:github])
      end)

    Standard.validate!(standard)
    opts = Keyword.put(opts, :standard, standard)
    bound = providers!(standard.checks)
    providers = if opts[:plugins], do: providers, else: Map.merge(providers, bound)

    selected =
      for check <- Enum.uniq_by(standard.checks, & &1.fact), into: %{} do
        {module, _} =
          provider =
          providers[check.fact] ||
            raise(ArgumentError, "no plugin supplies fact #{inspect(check.fact)}")

        case Map.get(bound, check.fact, provider) do
          {^module, _} = configured -> {check.fact, configured}
          _ -> raise ArgumentError, "conflicting provider for fact #{inspect(check.fact)}"
        end
      end

    # Never read a check that the project skips on this platform.
    {skipped, checks} = Enum.split_with(standard.checks, & &1.metadata[:skip])
    {facts, sources} = readings(checks, selected, opts)
    skips = Map.new(skipped, &{&1.id, &1.metadata.skip})
    Plumbline.assess(standard, facts, [skips: skips] ++ sources)
  end

  defp readings(checks, selected, opts) do
    groups = Enum.group_by(checks, &Map.fetch!(selected, &1.fact))
    prerequisites = MapSet.new(Enum.flat_map(checks, & &1.requires))

    initial = %{reading: {%{}, []}, seen: MapSet.new(), met: %{}}

    final =
      Enum.reduce(checks, initial, fn check, state ->
        if Result.blocked_by(check, state.met) == [] do
          provider = selected[check.fact]
          state = read_once(state, check, provider, groups[provider], opts)
          record_prerequisite(state, check, prerequisites)
        else
          state
        end
      end)

    final.reading
  end

  defp record_prerequisite(state, check, prerequisites) do
    if MapSet.member?(prerequisites, check.id) and
         Result.evaluate(check, state.reading, state.met).status == :met do
      put_in(state.met[check.id], true)
    else
      state
    end
  end

  defp read_once(state, check, provider, group, opts) do
    if MapSet.member?(state.seen, check.fact) do
      state
    else
      keys = keys(provider, group, state)
      progress = opts[:progress]
      if progress, do: progress.(check.id, :start)
      {us, observation} = timed_read(check.id, provider, keys, opts)
      if progress, do: progress.(check.id, div(us, 1000))
      reading = Plugin.combine([state.reading, observation])
      %{state | reading: reading, seen: Enum.into(keys, state.seen)}
    end
  end

  # A custom command (for example, a contract suite) can run for minutes
  # without reporting any ExUnit events.
  defp timed_read(id, {module, _} = provider, keys, opts) do
    progress = opts[:progress]
    started = System.monotonic_time(:second)

    timer =
      if progress && module != Test do
        tick = fn -> progress.(id, {:running, System.monotonic_time(:second) - started}) end
        {:ok, ref} = :timer.apply_interval(30_000, tick, [])
        ref
      end

    try do
      :timer.tc(fn -> collect(provider, keys, opts) end)
    after
      if timer, do: :timer.cancel(timer)
    end
  end

  # Coverage and lesson paths must be known when the single ExUnit run starts.
  defp keys({Test, _}, checks, _), do: Enum.uniq(Enum.map(checks, & &1.fact))

  defp keys(_, checks, state) do
    for check <- checks,
        Result.blocked_by(check, state.met) == [],
        not MapSet.member?(state.seen, check.fact),
        uniq: true,
        do: check.fact
  end

  defp collect({plugin, options}, keys, opts) do
    if function_exported?(plugin, :observe, 2) do
      plugin.observe(keys, Keyword.merge(opts, options))
    else
      [key] = keys
      command = if options == [], do: plugin.command(), else: plugin.command(options)
      [{^key, run}] = Runner.run([{key, command}], opts[:env], opts[:command])
      result = if run.error, do: {:error, run.error}, else: {:ok, %{key => run.exit_code}}
      {facts, fields} = Plugin.result(keys, result)
      {facts, Keyword.put(fields, :evidence, %{key => Execution.evidence(run)})}
    end
  end

  defp providers!(checks) do
    pairs =
      for %{metadata: %{provider: plugin}} = check <- checks,
          do: {check, {plugin, check.metadata[:selection]}}

    Enum.reduce(pairs, %{}, fn {check, plugin}, providers ->
      if Map.get(providers, check.fact, plugin) != plugin,
        do: raise(ArgumentError, "multiple plugins supply fact #{inspect(check.fact)}")

      Map.put(providers, check.fact, plugin)
    end)
    |> Map.new(fn {key, {provider, _}} -> {key, provider} end)
  end
end
