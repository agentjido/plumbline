defmodule Plumbline.Catalog do
  @moduledoc "Built-in providers and activation rules shipped with this version of Plumbline."

  alias Plumbline.Credo
  alias Plumbline.Plugin.{Context, Spec}
  alias Plumbline.Plugins
  alias Plumbline.Standards

  @plugins %{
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
  }
  @credo_plugins %{
    oeditus_credo: Plugins.OeditusCredo,
    ex_slop: Plugins.ExSlop,
    jump_credo_checks: Plugins.JumpCredoChecks,
    lex_credo: Plugins.LexCredo,
    credo_contrib: Plugins.CredoContrib,
    credo_naming: Plugins.CredoNaming
  }

  @type candidate :: {atom(), boolean(), String.t()}

  @inputs ~w(mix.exs mix.lock .*.exs config/**/* lib/**/* priv/**/* test/**/* maintainer/lib/**/* guides/**/* examples/**/* docs/components/**/* *.md)

  @doc "Common project files tracked in addition to each provider's own declarations."
  @spec inputs() :: [Plumbline.Plugin.Spec.input()]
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
    Enum.find_value(Map.merge(@plugins, @credo_plugins), name, fn {key, provider} ->
      if name == provider, do: key
    end)
  end

  def key(name), do: Mix.raise("Invalid Plumbline plugin #{inspect(name)}.")

  @doc "Resolve a built-in name or return the external module."
  @spec module(term()) :: module()
  def module(name) do
    key = key(name)
    Map.get(@plugins, key, Map.get(@credo_plugins, key, key))
  end

  @doc "Identify the provider of a catalog entry, including independent practices."
  @spec provider(atom()) :: module()
  def provider(key) do
    if Keyword.has_key?(Standards.practices(), key), do: Plugins.Practice, else: module(key)
  end

  @doc "Bind a planned spec or adapt a legacy command for execution."
  @spec adapt(atom(), Plumbline.Plugin.command() | Spec.t()) :: {module(), Spec.t()}
  def adapt(key, %Spec{} = spec), do: {provider(key), spec}
  def adapt(:coverage, command), do: {Plugins.Coverage, Plugins.Coverage.from_command(command)}

  def adapt(key, command) do
    module = provider(key)
    {module, Spec.validate!(Spec.command(command), module)}
  end

  @doc "Resolve the host policy before presenting any contributions."
  @spec prepare(Plumbline.Plan.t()) :: Plumbline.Plan.t()
  defdelegate prepare(entries), to: Credo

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
  def credo_packages, do: Map.keys(@credo_plugins)

  @doc "Resolve independent practice checks outside the cumulative standards."
  @spec practices(keyword(), Context.t()) :: [{atom(), String.t(), Plumbline.Plugin.Spec.t()}]
  defdelegate practices(overrides, context), to: Plugins.Practice, as: :entries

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
  def steps, do: [:coverage | Keyword.keys(Standards.practices())]

  @doc "Run a requested focused check without saving full-plan evidence."
  @spec focused(String.t(), boolean()) :: :ok
  def focused("coverage", agent), do: Plumbline.CoverageReport.run(agent)
  def focused(name, agent), do: Plugins.Practice.focused(name, agent)

  @doc "Return the baseline and optional providers in policy order."
  @spec candidates(Context.t()) :: [candidate()]
  def candidates(context) do
    defaults = Enum.map(Standards.keys(), &default(&1, context.project[:lockfile] || "mix.lock"))
    optional = credo_packages() ++ Enum.map(Standards.tools(), &elem(&1, 0))
    defaults ++ for app <- optional, do: {app, app in context.deps, "direct dependency"}
  end

  @doc "Select the standalone baseline without project-specific checks."
  @spec baseline() :: [atom()]
  def baseline do
    Enum.filter(Standards.keys(), &(activation(&1) == :baseline))
  end

  defp activation(:format), do: :formatter
  defp activation(:compile), do: :built_in
  defp activation(:unused_deps), do: :lockfile
  defp activation(key) when key in [:package_rules, :inventory], do: :opt_in
  defp activation(_), do: :baseline

  defp default(key, lockfile) do
    case activation(key) do
      :formatter -> {key, File.regular?(".formatter.exs"), ".formatter.exs"}
      :lockfile -> {key, File.regular?(lockfile), lockfile}
      :built_in -> {key, true, "built-in"}
      :opt_in -> {key, false, "explicit opt-in"}
      :baseline -> {key, true, "baseline"}
    end
  end
end
