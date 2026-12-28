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

  # Never hand credentials to the process that evaluates a pull request's files.
  @secrets ~w(GITHUB_TOKEN GH_TOKEN ACTIONS_RUNTIME_TOKEN ACTIONS_ID_TOKEN_REQUEST_TOKEN HEX_API_KEY)

  @doc "Read a complete project snapshot without loading its code into the comparison process."
  @spec read!(Path.t(), String.t(), Path.t()) :: map()
  def read!(dir, label, out), do: read_in_vm!(dir, label, out, :dump, Mix.env())

  defp read_in_vm!(dir, label, out, operation, mix_env) do
    paths = Enum.flat_map(:code.get_path(), &["-pa", List.to_string(&1)])

    env = [
      {"PLUMBLINE_RATCHET_OUT", Path.expand(out)},
      {"MIX_ENV", to_string(mix_env)} | Enum.map(@secrets, &{&1, nil})
    ]

    code = ~s|Plumbline.Ratchet.#{operation}(System.fetch_env!("PLUMBLINE_RATCHET_OUT"))|

    {output, status} =
      System.cmd(System.find_executable("elixir"), paths ++ ["-e", code],
        cd: dir,
        env: env,
        stderr_to_stdout: true
      )

    with 0 <- status,
         {:ok, json} <- File.read(out),
         {:ok, data} <- JSON.decode(json),
         true <- valid?(operation, data) do
      data
    else
      _ -> Mix.raise("Cannot read the standard of #{label}:\n#{String.trim(output)}")
    end
  end

  defp valid?(:dump, %{"checks" => %{}, "contracts" => %{}, "ignores" => %{"coverage" => entries}}),
       do: valid?(:dump_coverage, entries)

  defp valid?(:dump_coverage, entries) when is_list(entries), do: Enum.all?(entries, &is_binary/1)
  defp valid?(_, _), do: false

  @doc """
  Write the snapshot of the project in the current directory to `out`.

  Run it in a separate BEAM with the project as its working directory. It
  loads the project's Mix configuration before resolving the standard.
  """
  @spec dump(Path.t()) :: :ok
  def dump(out) do
    Mix.start()
    # Coverage runs under MIX_ENV=test, even when the standard runs in dev.
    # Load mix.exs afresh so module attributes also see the test environment.
    coverage =
      if Mix.env() != :test, do: read_in_vm!(".", "test coverage", out, :dump_coverage, :test)

    dump_project(out, fn project ->
      snapshot(Config.load!(".plumbline.exs"),
        version: project[:version],
        contracts: PublicAPI.contracts(),
        ignores: %{"doctor" => doctor_ignores()}
      )
      |> put_in(["ignores", "coverage"], coverage || coverage_ignores(project))
    end)
  end

  @doc "Read coverage exclusions from a project loaded in a separate test VM."
  @spec dump_coverage(Path.t()) :: :ok
  def dump_coverage(out) do
    Mix.start()
    dump_project(out, &coverage_ignores/1)
  end

  defp dump_project(out, read) do
    Mix.Project.in_project(:plumbline_ratchet, ".", fn _ ->
      Mix.Task.run("loadconfig")
      File.write!(out, JSON.encode!(read.(Mix.Project.config())))
    end)
  end

  defp coverage_ignores(project),
    do: ignore_entries(get_in(project, [:test_coverage, :ignore_modules]) || [])

  defp ignore_entries(entries), do: entries |> Enum.map(&term/1) |> Enum.uniq() |> Enum.sort()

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
          {to_string(kind), ignore_entries(entries)}
        end)
    }
  end

  defp check(%Check{metadata: meta} = check) do
    {plugin, options} = meta[:provider] || {nil, []}
    skip = get_in(meta, [:exemption, :on]) || []

    %{
      "fact" => check.fact,
      "required" => not Plumbline.Result.review?(check),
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

  Keep the snapshot flag for comparisons with earlier versions and informational reviews.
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
          %{"required" => false} -> [{:loosened, "check #{id} became informational"}]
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
    old = normalize_selection(old)
    new = normalize_selection(new)
    keys = Enum.uniq(Map.keys(old) ++ Map.keys(new))

    Enum.flat_map(Enum.sort(keys), fn key ->
      selection_key(id, key, old[key], new[key])
    end)
  end

  defp selection(id, old, new),
    do: [{:loosened, "check #{id}: selection #{inspect(old)} -> #{inspect(new)}"}]

  # A scenario's line locates the declaration. The title and steps define it.
  defp normalize_selection(%{"feature" => _, "steps" => _} = selection),
    do: Map.delete(selection, "line")

  defp normalize_selection(%{"file" => file} = selection) when is_binary(file),
    do: selection |> Map.delete("file") |> Map.put("files", [file])

  defp normalize_selection(selection), do: selection

  defp selection_key(_, _, same, same), do: []

  defp selection_key(id, "min", old, new) when is_number(old) and is_number(new),
    do: [{if(new < old, do: :loosened, else: :tightened), "check #{id}: min #{old} -> #{new}"}]

  defp selection_key(id, "scenarios", old, new)
       when (is_map(old) or is_nil(old)) and (is_map(new) or is_nil(new)) do
    old = old || %{}
    new = new || %{}
    names = Enum.sort(Enum.uniq(Map.keys(old) ++ Map.keys(new)))

    for name <- names,
        old[name] != new[name],
        do: scenario_change("check #{id}: scenario #{inspect(name)}", old[name], new[name])
  end

  defp selection_key(id, "files", old, new) when is_list(old) and is_list(new) do
    for(file <- old -- new, do: {:loosened, "check #{id}: file #{file} removed"}) ++
      for file <- new -- old, do: {:tightened, "check #{id}: file #{file} added"}
  end

  defp selection_key(id, key, old, new),
    do: [{:loosened, "check #{id}: #{key} #{inspect(old)} -> #{inspect(new)}"}]

  defp scenario_change(label, nil, new), do: {:tightened, "#{label} added with min #{new}"}
  defp scenario_change(label, _, nil), do: {:loosened, "#{label} removed"}

  defp scenario_change(label, old, new),
    do: {if(new < old, do: :loosened, else: :tightened), "#{label} #{old} -> #{new}"}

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
    for(item <- old -- new, do: {:breaking, "contract #{m}: - #{declaration(item)}"}) ++
      for item <- new -- old, do: {:tightened, "contract #{m}: + #{declaration(item)}"}
  end

  # One approval entry occupies one line. Preserve every byte of multiline types.
  defp declaration(item) do
    if String.contains?(item, ["\n", "\r"]), do: JSON.encode!(item), else: item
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

  defp breaking_bump?(old, new) do
    cond do
      Version.compare(new, old) != :gt -> false
      new.major > old.major -> true
      old.major == 0 and new.minor > old.minor -> true
      true -> major_prerelease?(old) and major_prerelease?(new)
    end
  end

  defp major_prerelease?(version),
    do: version.minor == 0 and version.patch == 0 and version.pre != []
end
