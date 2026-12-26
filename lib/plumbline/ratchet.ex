defmodule Plumbline.Ratchet do
  @moduledoc false
  # Compare the standard of a change with the standard of its base commit.
  # A snapshot is plain JSON data, so the process that compares two trees
  # never evaluates code from either of them.

  alias Plumbline.{Check, Config, Standard}
  alias Plumbline.Plugins.PublicAPI

  @approvals "test/plumbline/approvals"

  @type finding :: {:tightened | :loosened | :breaking, String.t()}
  @type approval :: %{reason: String.t(), changes: [String.t()]}

  @doc "The approval file for a pull request number, relative to the project root."
  @spec approval_path(pos_integer()) :: Path.t()
  def approval_path(pr), do: Path.join(@approvals, "#{pr}.standard")

  @doc """
  Write the snapshot of the project in the current directory to `out`.

  Run it in a separate BEAM with the project as its working directory. It
  evaluates `mix.exs`, `.plumbline.exs` and `.doctor.exs` from that project.
  """
  @spec dump(Path.t()) :: :ok
  def dump(out) do
    Mix.start()
    project = Mix.Project.in_project(:plumbline_ratchet, ".", fn _ -> Mix.Project.config() end)

    snapshot =
      snapshot(Config.load!(".plumbline.exs"),
        version: project[:version],
        contracts: PublicAPI.contracts(),
        ignores: %{
          "coverage" => get_in(project, [:test_coverage, :ignore_modules]) || [],
          "doctor" => doctor_ignores()
        }
      )

    File.write!(out, JSON.encode!(snapshot))
  end

  defp doctor_ignores do
    if File.regular?(".doctor.exs") do
      config = elem(Code.eval_file(".doctor.exs"), 0)
      config = if is_struct(config) or is_map(config), do: Map.to_list(config), else: config
      Enum.flat_map([:ignore_modules, :ignore_paths], &List.wrap(config[&1]))
    else
      []
    end
  end

  @doc "Reduce a resolved standard and its exceptions to comparable JSON data."
  @spec snapshot(Standard.t(), keyword()) :: map()
  def snapshot(%Standard{checks: checks}, opts) do
    %{
      "version" => opts[:version],
      "checks" => Map.new(checks, &{&1.id, check(&1)}),
      "contracts" =>
        Map.new(opts[:contracts] || %{}, fn {module, c} -> {inspect(module), contract(c)} end),
      "ignores" =>
        Map.new(opts[:ignores] || %{}, fn {kind, entries} ->
          {to_string(kind), entries |> Enum.map(&term/1) |> Enum.uniq() |> Enum.sort()}
        end)
    }
  end

  defp check(%Check{metadata: meta} = check) do
    {plugin, options} = meta[:provider] || {nil, []}
    skip = get_in(meta, [:exemption, :on]) || []

    %{
      "fact" => check.fact,
      "required" => check.required,
      "rule" => plain(check.rule),
      "provider" => term({plugin, options}),
      "selection" => plain(meta[:selection]),
      "skip" => skip |> Enum.map(&to_string/1) |> Enum.sort()
    }
  end

  defp contract(:internal), do: "internal"

  defp contract({declarations, deny}) do
    rules = for rule <- deny, do: if(rule == :hidden, do: "hidden", else: deny(rule))
    %{"declarations" => Enum.sort(declarations), "deny" => Enum.sort(rules)}
  end

  defp deny({name, arity}), do: "#{name}/#{arity}"

  defp plain(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), plain(v)} end)

  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(value) when is_atom(value) and value not in [nil, true, false], do: to_string(value)
  defp plain(value) when is_binary(value) or is_number(value) or is_atom(value), do: value
  defp plain(value), do: term(value)

  defp term(value),
    do:
      inspect(value,
        limit: :infinity,
        printable_limit: :infinity,
        custom_options: [sort_maps: true]
      )

  @doc """
  List each change to the required checks, exceptions and API contracts.

  A goal never binds, so only checks that the base requires can loosen.
  """
  @spec compare(map(), map()) :: [finding()]
  def compare(base, head) do
    checks(base["checks"], head["checks"]) ++
      ignores(base["ignores"], head["ignores"]) ++
      contracts(base["contracts"], head["contracts"])
  end

  defp checks(base, head) do
    required = for {id, %{"required" => true}} <- base, into: MapSet.new(), do: id

    existing =
      Enum.flat_map(Enum.sort(required), fn id ->
        case head[id] do
          nil -> [{:loosened, "check #{id} removed"}]
          %{"required" => false} -> [{:loosened, "check #{id} became a goal"}]
          new -> check_changes(id, base[id], new)
        end
      end)

    added =
      for {id, %{"required" => true}} <- Enum.sort(head), id not in required do
        if base[id],
          do: {:tightened, "check #{id} became required"},
          else: {:tightened, "check #{id} added"}
      end

    existing ++ added
  end

  defp check_changes(id, old, new) do
    changed = fn field, kind ->
      if old[field] == new[field],
        do: [],
        else: [{kind, "check #{id}: #{field} #{old[field]} -> #{new[field]}"}]
    end

    changed.("fact", :loosened) ++
      changed.("provider", :loosened) ++
      rule(id, old["rule"], new["rule"]) ++
      selection(id, old["selection"], new["selection"]) ++
      skips(id, old["skip"], new["skip"])
  end

  defp rule(_, same, same), do: []

  defp rule(id, old, new) do
    text = "check #{id}: #{describe(old)} -> #{describe(new)}"

    case {bounds(old), bounds(new)} do
      {{min, max}, {new_min, new_max}} ->
        looser = looser?(new_min, min, &</2) or looser?(new_max, max, &>/2)
        [{if(looser, do: :loosened, else: :tightened), text}]

      _ ->
        [{:loosened, text}]
    end
  end

  defp bounds(rule) do
    if Map.keys(rule) -- ["min", "max"] == [], do: {rule["min"], rule["max"]}
  end

  # A missing bound is unbounded. Removing one loosens the rule.
  defp looser?(nil, nil, _), do: false
  defp looser?(nil, _, _), do: true
  defp looser?(_, nil, _), do: false
  defp looser?(new, old, beyond), do: beyond.(new, old)

  defp describe(rule) do
    Enum.map_join(~w(min max equals direction), " ", fn key ->
      if Map.has_key?(rule, key), do: "#{key} #{inspect(rule[key])}", else: ""
    end)
    |> String.split()
    |> Enum.join(" ")
  end

  defp selection(_, same, same), do: []

  defp selection(id, old, new) when is_map(old) and is_map(new) do
    keys = Enum.uniq(Map.keys(old) ++ Map.keys(new))

    Enum.flat_map(Enum.sort(keys), fn key ->
      selection_key(id, key, old[key], new[key])
    end)
  end

  defp selection(id, old, new),
    do: [{:loosened, "check #{id}: selection #{inspect(old)} -> #{inspect(new)}"}]

  defp selection_key(_, _, same, same), do: []

  defp selection_key(id, "min", old, new) when is_number(old) and is_number(new),
    do: [{if(new < old, do: :loosened, else: :tightened), "check #{id}: min #{old} -> #{new}"}]

  defp selection_key(id, "scenarios", old, new) when is_map(old) and is_map(new) do
    names = Enum.sort(Enum.uniq(Map.keys(old) ++ Map.keys(new)))

    for name <- names, old[name] != new[name] do
      case {old[name], new[name]} do
        {nil, n} -> {:tightened, "check #{id}: scenario #{inspect(name)} added with min #{n}"}
        {_, nil} -> {:loosened, "check #{id}: scenario #{inspect(name)} removed"}
        {o, n} when n < o -> {:loosened, "check #{id}: scenario #{inspect(name)} #{o} -> #{n}"}
        {o, n} -> {:tightened, "check #{id}: scenario #{inspect(name)} #{o} -> #{n}"}
      end
    end
  end

  defp selection_key(id, "files", old, new) when is_list(old) and is_list(new) do
    for(file <- old -- new, do: {:loosened, "check #{id}: file #{file} removed"}) ++
      for file <- new -- old, do: {:tightened, "check #{id}: file #{file} added"}
  end

  defp selection_key(id, key, old, new),
    do: [{:loosened, "check #{id}: #{key} #{inspect(old)} -> #{inspect(new)}"}]

  defp skips(id, old, new) do
    for(platform <- new -- old, do: {:loosened, "check #{id}: skipped on #{platform}"}) ++
      for platform <- old -- new, do: {:tightened, "check #{id}: runs on #{platform}"}
  end

  defp ignores(base, head) do
    kinds = Enum.sort(Enum.uniq(Map.keys(base) ++ Map.keys(head)))

    Enum.flat_map(kinds, fn kind ->
      old = base[kind] || []
      new = head[kind] || []

      for(entry <- new -- old, do: {:loosened, "ignore #{kind} #{entry} added"}) ++
        for entry <- old -- new, do: {:tightened, "ignore #{kind} #{entry} removed"}
    end)
  end

  defp contracts(base, head) do
    modules = Enum.sort(Enum.uniq(Map.keys(base) ++ Map.keys(head)))
    Enum.flat_map(modules, &contract_changes(&1, base[&1], head[&1]))
  end

  defp contract_changes(_, same, same), do: []
  defp contract_changes(m, nil, _), do: [{:tightened, "contract #{m} added"}]
  defp contract_changes(m, _, nil), do: [{:breaking, "contract #{m} removed"}]
  defp contract_changes(m, "internal", _), do: [{:tightened, "contract #{m} became public"}]
  defp contract_changes(m, _, "internal"), do: [{:breaking, "contract #{m} became internal"}]

  defp contract_changes(m, old, new) do
    declarations(m, old["declarations"], new["declarations"]) ++
      for(
        rule <- old["deny"] -- new["deny"],
        do: {:loosened, "contract #{m}: deny #{rule} removed"}
      ) ++
      for rule <- new["deny"] -- old["deny"],
          do: {:tightened, "contract #{m}: deny #{rule} added"}
  end

  defp declarations(m, old, new) do
    for(item <- old -- new, do: {:breaking, "contract #{m}: - #{item}"}) ++
      for item <- new -- old, do: {:tightened, "contract #{m}: + #{item}"}
  end

  @doc """
  Parse an approval file. It needs one `reason:` line and one `change:`
  line for each loosening, copied from the ratchet output.
  """
  @spec parse_approval(String.t()) :: {:ok, approval()} | {:error, String.t()}
  def parse_approval(source) do
    lines = source |> String.split("\n") |> Enum.map(&String.trim/1)
    entries = for line <- lines, line != "", not String.starts_with?(line, "#"), do: entry(line)
    reasons = for {:reason, reason} <- entries, do: reason
    changes = for {:change, change} <- entries, do: change

    cond do
      :error in entries -> {:error, "start each line with reason: or change:"}
      length(reasons) != 1 or hd(reasons) == "" -> {:error, "give exactly one nonblank reason:"}
      changes == [] -> {:error, "name each approved change with change:"}
      true -> {:ok, %{reason: hd(reasons), changes: changes}}
    end
  end

  defp entry("reason:" <> reason), do: {:reason, String.trim(reason)}
  defp entry("change:" <> change), do: {:change, String.trim(change)}
  defp entry(_), do: :error

  @doc """
  Decide whether the findings pass. Every loosening and breaking change
  needs a matching `change:` line. Every `change:` line must match one.
  A breaking API change also needs a breaking version bump.
  """
  @spec verdict([finding()], {:ok, approval()} | {:error, String.t()} | nil, keyword()) :: map()
  def verdict(findings, approval, opts) do
    needed = for {kind, text} <- findings, kind in [:loosened, :breaking], do: text
    breaking? = Enum.any?(findings, &match?({:breaking, _}, &1))

    problems =
      approval_problems(needed, approval, opts[:approval_path]) ++
        if(breaking?, do: version_problems(opts[:base_version], opts[:version]), else: [])

    %{passed: problems == [], findings: findings, problems: problems}
  end

  defp approval_problems([], nil, _), do: []

  defp approval_problems(_, nil, nil),
    do: ["Pass --pr with the pull request number to read its approval file."]

  defp approval_problems(_, nil, path),
    do: ["Add #{path} with a reason: line and a change: line for each loosening."]

  defp approval_problems(_, {:error, message}, path), do: ["#{path}: #{message}"]

  defp approval_problems(needed, {:ok, %{changes: changes}}, path) do
    for(text <- needed -- changes, do: "Not approved in #{path}: #{text}") ++
      for text <- changes -- needed,
          do: "#{path} approves a change this diff does not make: #{text}"
  end

  defp version_problems(base, head) do
    with {:ok, old} <- parse_version(base),
         {:ok, new} <- parse_version(head),
         true <- breaking_bump?(old, new) do
      []
    else
      _ -> ["A breaking API change needs a breaking version bump. Base #{base}, head #{head}."]
    end
  end

  defp parse_version(version) when is_binary(version), do: Version.parse(version)
  defp parse_version(_), do: :error

  # A prerelease of a new major version may still break its own API.
  defp breaking_bump?(old, new) do
    cond do
      Version.compare(new, old) != :gt -> false
      old.pre != [] and old.minor == 0 and old.patch == 0 -> new.major >= old.major
      old.major == 0 -> new.major > 0 or new.minor > old.minor
      true -> new.major > old.major
    end
  end
end
