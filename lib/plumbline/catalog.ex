defmodule Plumbline.Catalog do
  @moduledoc "Built-in providers and activation rules shipped with this version of Plumbline."

  alias Plumbline.Credo
  alias Plumbline.Plugin.{Context, Spec}
  alias Plumbline.Plugins
  alias Plumbline.Standards

  @plugins [
    ex_dna: Plugins.ExDNA,
    covenant: Plugins.Covenant,
    reach: Plugins.Reach,
    xref: Plugins.Xref,
    credo: Plugins.Credo,
    maintainability: Plugins.Maintainability,
    doctor: Plugins.Doctor,
    package_rules: Plugins.PackageRules,
    inventory: Plugins.Inventory,
    dialyzer: Plugins.Dialyzer,
    format: Plugins.Format,
    compile: Plugins.Compile,
    coverage: Plugins.Coverage,
    unused_deps: Plugins.UnusedDeps
  ]
  @credo_plugins [
    credo_contrib: Plugins.CredoContrib,
    credo_naming: Plugins.CredoNaming,
    ex_slop: Plugins.ExSlop,
    jump_credo_checks: Plugins.JumpCredoChecks,
    lex_credo: Plugins.LexCredo,
    oeditus_credo: Plugins.OeditusCredo
  ]

  @practices Keyword.keys(Standards.practices())

  @type contribution :: Credo.pack()
  @type candidate :: {atom(), boolean(), String.t()}

  @inputs ~w(mix.exs mix.lock .*.exs config/**/* lib/**/* priv/**/* test/**/* maintainer/lib/**/* guides/**/* examples/**/* docs/components/**/* *.md)

  @doc "Common project files tracked in addition to each provider's own declarations."
  @spec inputs() :: [Spec.input()]
  def inputs, do: Enum.map(@inputs, &{:glob, &1})

  @doc "Keep lock decisions and generated reports out of project fingerprints."
  @spec generated?(Path.t()) :: boolean()
  def generated?("cover/" <> _), do: true

  def generated?(path),
    do:
      path in ~w(plumbline.lock test/contracts/coverage.json test/contracts/coverage.static.json)

  @doc "Identify loaded providers and rule implementations, including local path dependencies."
  @spec revisions(list()) :: [{module(), binary() | nil}]
  def revisions(plan) do
    providers = for {key, _, check} <- plan, check != nil, do: provider(key)
    rules = for {_, _, {:credo, _, modules}} <- plan, mod <- modules, do: mod

    for mod <- Enum.uniq([__MODULE__, Standards, Credo | providers ++ rules]) do
      {mod, if(Code.ensure_loaded?(mod), do: mod.module_info(:md5))}
    end
  end

  @doc "Resolve module aliases before selection so defaults and previews keep the same identity."
  @spec key(atom()) :: atom()
  def key(:plumbline_credo), do: :maintainability

  def key(name) when is_atom(name) do
    {key, _} = List.keyfind(@plugins ++ @credo_plugins, name, 1, {name, nil})
    key
  end

  def key(name), do: Mix.raise("Invalid Plumbline plugin #{inspect(name)}.")

  @doc "Resolve a built-in name or return the external module."
  @spec module(term()) :: module()
  def module(name), do: Keyword.get(@plugins ++ @credo_plugins, key(name), name)

  @doc "Identify the provider of a catalog entry, including independent practices."
  @spec provider(atom()) :: module()
  def provider(key) when key in @practices, do: Plugins.Practice
  def provider(key), do: module(key)

  @doc "Apply the host policy and add independent checks in policy order."
  @spec prepare(Plumbline.Plan.t(), [Plumbline.Plan.selection()], Context.t()) ::
          Plumbline.Plan.t()
  def prepare(entries, steps, context),
    do: Credo.prepare(entries ++ Plugins.Practice.entries(steps, context))

  @doc "Reduce all contributions to executable commands."
  @spec commands(Plumbline.Plan.t()) :: Plumbline.Plan.t()
  defdelegate commands(entries), to: Credo

  @doc "Project the public rule list without exposing contributions to the runner."
  @spec rules_for(Plumbline.Plan.t()) :: [{module(), keyword()}]
  defdelegate rules_for(plan), to: Credo

  @doc "Resolve the trusted check ID, including shared rule contributions."
  @spec id(Plumbline.Plan.entry()) :: String.t()
  def id({_, _, {:credo, _, _}}), do: Standards.task(:maintainability)
  def id({key, _, _}), do: Standards.task(key)

  @doc "Return the traditional name for a public command. Execution uses the plan key."
  @spec name(nonempty_list(String.t())) :: String.t()
  def name(["credo" | _] = args) do
    if args == Credo.args(), do: Standards.task(:maintainability), else: Standards.task(:credo)
  end

  def name(["plumbline.step", step | _]), do: step
  def name(["plumbline.api.check" | _]), do: "api"
  def name(["plumbline.coverage", _]), do: "coverage"
  def name([name | _]), do: name

  @doc "Return the optional rule packages in discovery order."
  @spec credo_packages() :: [atom()]
  def credo_packages, do: Keyword.keys(@credo_plugins)

  @doc "Identify project settings and tools for the human report."
  @spec detected(keyword(), [atom()]) :: [String.t() | atom()]
  def detected(project, deps) do
    files =
      Enum.filter(
        ~w(.plumbline.exs .formatter.exs .credo.exs config/.credo.exs .doctor.exs),
        &File.regular?/1
      )

    settings = for key <- [:dialyzer, :xref], project[key] not in [nil, []], do: "mix.exs #{key}"

    tools = Enum.filter(~w(boundary covenant burnish ragex)a, &(&1 in deps))

    files ++ settings ++ tools
  end

  @doc "Return the available focused checks in help order."
  @spec steps() :: [atom()]
  def steps, do: [:coverage | @practices]

  @doc "Run an independent check with the exact requirements supplied by the parent."
  @spec step(String.t(), [String.t()]) :: :ok
  def step(name, ids), do: Plugins.Practice.execute(Plugins.Practice.resolve(name), ids, false)

  @doc "Run a requested focused check without saving full-plan evidence."
  @spec focused(String.t(), boolean(), Plumbline.Plan.t()) :: :ok
  def focused("coverage", agent, plan) do
    {_, _, spec} = List.keyfind(plan, :coverage, 0)
    Plugins.Coverage.focused(spec, agent)
  end

  def focused(name, agent, plan), do: Plugins.Practice.focused(name, agent, plan)

  @doc "Return the baseline and optional providers in policy order."
  @spec candidates(Context.t()) :: [candidate()]
  def candidates(context) do
    defaults = Enum.map(Standards.keys(), &default(&1, context.project[:lockfile] || "mix.lock"))
    optional = credo_packages() ++ Enum.map(Standards.tools(), &elem(&1, 0))
    defaults ++ for app <- optional, do: {app, app in context.deps, "direct dependency"}
  end

  @baseline [:xref, :credo, :maintainability, :coverage, :doctor, :dialyzer]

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
