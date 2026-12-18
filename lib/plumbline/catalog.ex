defmodule Plumbline.Catalog do
  @moduledoc "Built-in providers and activation rules shipped with this version of Plumbline."

  alias Plumbline.Contract.Context
  alias Plumbline.Executor
  alias Plumbline.Mutation.Reports
  alias Plumbline.Plugins
  alias Plumbline.Standards

  @plugins [
    ex_dna: Plugins.ExDNA,
    reach: Plugins.Reach,
    xref: Plugins.Xref,
    credo: Plugins.Credo,
    plumbline_credo: Plugins.PlumblineCredo,
    doctor: Plugins.Doctor,
    package_rules: Plugins.PackageRules,
    inventory: Plugins.Inventory,
    dialyzer: Plugins.Dialyzer,
    format: Plugins.Format,
    compile: Plugins.Compile,
    coverage: Plugins.Coverage,
    unused_deps: Plugins.UnusedDeps
  ]
  @practices Keyword.keys(Standards.practices())

  @type candidate :: {atom(), boolean(), String.t()}

  @doc "Translate the former contract switch to a single native obligations check."
  @spec overrides(keyword(), Context.t()) :: keyword()
  def overrides(settings, context) do
    {legacy, settings} = Keyword.pop(settings, :covenant, :covenant in context.deps)

    case legacy do
      true -> Keyword.put_new(settings, :obligations, true)
      false -> settings
      _ -> Mix.raise("Use obligations: [enabled: true, required: [...]] in .plumbline.exs.")
    end
  end

  @doc "Read supplementary reports from enabled built-in tools for climb only."
  @spec climb_notes([Plumbline.Plan.entry()], function(), [String.t()]) :: String.t()
  def climb_notes(plan, fingerprint, shown \\ []) do
    case List.keyfind(plan, :obligations, 0) do
      {:obligations, _, spec} when not is_nil(spec) ->
        Reports.preview(fingerprint, shown) <> Plugins.CovenantMutations.preview()

      _ ->
        ""
    end
  end

  @doc "Identify loaded providers, including local path dependencies."
  @spec revisions(list()) :: [{module(), binary() | nil}]
  def revisions(plan) do
    providers = for {key, _, check} <- plan, check != nil, do: provider(key)
    workers = if Plugins.Coverage in providers, do: [Mix.Tasks.Plumbline.Coverage], else: []

    proofs =
      if Plugins.Practice in providers or Plugins.TestSuite in providers do
        [
          Plumbline.Behavior,
          Plumbline.Behavior.Feature,
          Plumbline.Behavior.Scenarios,
          Plumbline.Standard.Requirement,
          Plumbline.TestEvents,
          Plumbline.TestEvents.All,
          Plugins.Obligations,
          Plugins.TestEvidence,
          Plugins.Inventory
        ]
      else
        []
      end

    for mod <- Enum.uniq([__MODULE__, Standards | providers] ++ workers ++ proofs) do
      {mod, if(Code.ensure_loaded?(mod), do: mod.module_info(:md5))}
    end
  end

  @doc "Resolve module aliases before selection so defaults and previews keep the same identity."
  @spec key(atom()) :: atom()
  def key(name) when is_atom(name) do
    {key, _} = List.keyfind(@plugins, name, 1, {name, nil})
    key
  end

  def key(name), do: Mix.raise("Invalid Plumbline plugin #{inspect(name)}.")

  @doc "Resolve a built-in name or return the external module."
  @spec module(term()) :: module()
  def module(name), do: Keyword.get(@plugins, key(name), name)

  @doc "Identify the provider of a catalog entry, including independent practices."
  @spec provider(atom()) :: module()
  def provider(key) when key in @practices, do: Plugins.Practice
  def provider(key), do: module(key)

  @doc "Plan independent checks in policy order."
  @spec practices([Plumbline.Plan.selection()], Context.t()) :: Plumbline.Plan.t()
  defdelegate practices(steps, context), to: Plugins.Practice, as: :entries

  @doc "List focused checks by their plan keys, including configured external providers."
  @spec steps(Plumbline.Plan.t()) :: [atom()]
  def steps(plan \\ []) do
    configured = for {key, _, %Plumbline.Contract.Spec{}} <- plan, do: key

    for key <- Enum.uniq(Standards.keys() ++ @practices ++ configured),
        mod = provider(key),
        Code.ensure_loaded?(mod),
        function_exported?(mod, :focused, 3) or (mod == key and key in configured),
        do: key
  end

  @doc "Run an independent check with the exact requirements supplied by the parent."
  @spec step(String.t(), [String.t()]) :: :ok
  def step(name, ids), do: Plugins.Practice.execute(Plugins.Practice.resolve(name), ids, false)

  @doc "Run a requested focused check without saving full-plan evidence."
  @spec focused(String.t(), boolean(), Plumbline.Plan.t()) :: :ok
  def focused(name, agent, plan) do
    key =
      Enum.find(steps(plan), &(Standards.task(&1) == name)) ||
        Mix.raise("Unknown step #{name}.")

    {_, _, spec} = List.keyfind(plan, key, 0, {key, nil, nil})
    mod = provider(key)

    if function_exported?(mod, :focused, 3) do
      mod.focused(key, spec, agent)
    else
      run_plugin(%{id: name, provider: mod, spec: spec}, agent)
    end
  end

  defp run_plugin(check, agent) do
    device = if agent, do: :stderr, else: :stdio
    result = Executor.run(check, &System.cmd/3, device)
    status = if result.exit_code == 0, do: :pass, else: :fail

    if agent do
      data = Map.take(result, [:exit_code, :metrics, :findings])
      IO.puts(JSON.encode!(Map.merge(data, %{step: result.id, status: status})))
    else
      Mix.shell().info("#{result.id} #{status}")
    end

    if status == :fail, do: Mix.raise("#{result.id} failed", exit_status: 1)
    :ok
  end

  @doc "Identify project settings and tools for the human report."
  @spec detected(keyword(), [atom()]) :: [String.t() | atom()]
  def detected(project, deps) do
    files =
      Enum.filter(
        ~w(.plumbline.exs .formatter.exs .doctor.exs),
        &File.regular?/1
      )

    settings = for key <- [:dialyzer, :xref], project[key] not in [nil, []], do: "mix.exs #{key}"

    tools = Enum.filter(~w(boundary burnish ragex)a, &(&1 in deps))

    files ++ settings ++ tools
  end

  @doc "Return the baseline and optional providers in policy order."
  @spec candidates(Context.t()) :: [candidate()]
  def candidates(context) do
    defaults = Enum.map(Standards.keys(), &default(&1, context.project[:lockfile] || "mix.lock"))
    optional = Enum.map(Standards.tools(), &elem(&1, 0))
    defaults ++ for app <- optional, do: {app, app in context.deps, "direct dependency"}
  end

  @baseline [:xref, :credo, :plumbline_credo, :coverage, :doctor, :dialyzer]

  @doc "Select the standalone baseline in standard order."
  @spec baseline() :: [atom()]
  def baseline, do: Enum.filter(Standards.keys(), &(&1 in @baseline))

  defp default(key, _) when key in @baseline, do: {key, true, "baseline"}
  defp default(:compile, _), do: {:compile, true, "built-in"}
  defp default(:format, _), do: {:format, File.regular?(".formatter.exs"), ".formatter.exs"}
  defp default(:unused_deps, path), do: {:unused_deps, File.regular?(path), path}

  defp default(key, _) when key in [:inventory, :package_rules],
    do: {key, false, "explicit opt-in"}
end
