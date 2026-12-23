defmodule Plumbline.Plugins.GitHub.Snapshot do
  @moduledoc false
  alias Plumbline.Plugin
  alias Plumbline.Plugins.GitHub.{Document, Protection, Settings, Workflows}

  @files %{
    ci_yaml: [".github/workflows/ci.yml"],
    release_yaml: [".github/workflows/release.yml"],
    release_verification: [".github/scripts/verify-release.sh"],
    mix_exs: ["mix.exs"],
    codeowners: [".github/CODEOWNERS", "CODEOWNERS", "docs/CODEOWNERS"],
    security_md: [".github/SECURITY.md", "SECURITY.md", "docs/SECURITY.md"],
    dependabot: [".github/dependabot.yml", ".github/dependabot.yaml"]
  }

  @doc "Read each selected resource once. Keep only scalar facts and their sources."
  @spec observe([String.t()], keyword(), (String.t() -> tuple())) :: Plugin.reading()
  def observe(keys, opts, reader) do
    selected = Map.new(keys, &{&1, inputs(&1)})
    resources = selected |> Map.values() |> List.flatten() |> Enum.uniq()
    base = "repos/" <> opts[:github]
    fetch = fn suffix -> reader.(base <> suffix) end
    needs_head = Enum.any?(resources, &head?/1)
    repo = if needs_head or :repo in resources, do: fetch.("")
    name = opts[:branch] || default_branch(repo)
    branch = if needs_head and is_binary(name), do: fetch.("/branches/#{encode(name)}")
    sha = revision(branch, name)

    params = %{
      branch: name,
      sha: sha,
      required_checks: opts[:required_checks],
      app_id: opts[:app_id]
    }

    resources = if needs_head, do: Enum.uniq([:branch | resources]), else: resources

    reads =
      for source <- resources, into: %{} do
        {suffix, result} = read(source, fetch, repo, branch, params)
        {source, {base <> suffix, result}}
      end

    observations(keys, selected, reads, params, opts, reader)
  end

  defp observations(keys, selected, reads, params, opts, reader) do
    data = for {key, {_, {:ok, value}}} <- reads, into: %{}, do: {key, value}
    extra = derived(data, params, opts, reader)

    for key <- keys do
      sources = selected[key]
      fact = String.replace_prefix(key, "github.", "")
      value = Map.get_lazy(extra, fact, fn -> Settings.value(key, data[hd(sources)]) end)
      reading(key, value, Enum.map(sources, &reads[&1]), params.sha)
    end
    |> Plugin.combine()
  end

  defp inputs("github.ci.main_run"), do: [:run]
  defp inputs("github.ci.required_checks"), do: [:checks]
  defp inputs("github.actions.ci_read_only"), do: [:ci_yaml]
  defp inputs("github.actions.pinned_callers"), do: [:ci_yaml, :release_yaml]

  defp inputs("github.ci." <> key) when key in ~w(events failure_gate locked_install standard),
    do: [:ci_yaml]

  defp inputs("github.branch.owner_review"), do: [:protection, :rules, :codeowners]
  defp inputs("github.branch." <> _), do: [:protection, :rules]
  defp inputs("github.release.version_match"), do: [:latest_release, :mix_exs]
  defp inputs("github.release.protected_tags"), do: [:rulesets]
  defp inputs("github.release.protected_publish"), do: [:release_yaml, :environments]
  defp inputs("github.release.pr_compatible"), do: [:release_yaml, :release_verification]

  defp inputs("github.release." <> key) when key in ~w(dry_run_default manual_main preflight),
    do: [:release_yaml]

  defp inputs(key), do: [Settings.path(key)]

  defp head?(resource),
    do: resource in [:branch, :protection, :rules, :run, :checks] or is_map_key(@files, resource)

  defp default_branch({:ok, %{"default_branch" => name}}) when is_binary(name) and name != "",
    do: name

  defp default_branch(_), do: nil
  defp encode(name), do: URI.encode(name, &URI.char_unreserved?/1)

  defp revision({:ok, %{"commit" => %{"sha" => sha}} = branch}, name) when is_binary(sha) do
    if Map.get(branch, "name", name) == name and Regex.match?(~r/\A[0-9a-f]{40}\z/, sha), do: sha
  end

  defp revision(_, _), do: nil

  defp read(:repo, _, repo, _, _), do: {"", repo}
  defp read(key, get, _, _, _) when is_binary(key), do: {key, get.(key)}
  defp read(:latest_release, get, _, _, _), do: {"/releases/latest", get.("/releases/latest")}
  defp read(:environments, get, _, _, _), do: {"/environments", get.("/environments")}

  defp read(:rulesets, get, _, _, _) do
    path = "/rulesets?includes_parents=true"
    {path, rulesets(get.(path), get)}
  end

  defp read(_, _, _, _, %{branch: nil}), do: {"", {:error, :missing_default_branch}}
  defp read(:branch, _, _, branch, p), do: {"/branches/#{encode(p.branch)}", branch}

  defp read(:protection, get, _, _, p) do
    path = "/branches/#{encode(p.branch)}/protection"
    {path, get.(path)}
  end

  defp read(:rules, get, _, _, p) do
    path = "/rules/branches/#{encode(p.branch)}"
    {path, get.(path)}
  end

  defp read(_, _, _, {:error, reason}, p), do: {"/branches/#{encode(p.branch)}", {:error, reason}}

  defp read(_, _, _, _, %{sha: nil} = p),
    do: {"/branches/#{encode(p.branch)}", {:error, :missing_head_sha}}

  defp read(:run, get, _, _, p) do
    path =
      "/actions/workflows/ci.yml/runs?branch=#{encode(p.branch)}&event=push&head_sha=#{p.sha}&per_page=1"

    {path, get.(path)}
  end

  defp read(:checks, get, _, _, p) do
    path = "/commits/#{p.sha}/check-runs?app_id=#{p.app_id}&filter=latest&per_page=100"
    {path, get.(path)}
  end

  defp read(key, get, _, _, p) do
    if key in [:ci_yaml, :release_yaml, :dependabot] and not Document.available?(),
      do: {"", {:error, :yaml_unavailable}},
      else: file(@files[key], p.sha, get)
  end

  defp file([first | rest], sha, get) do
    path = "/contents/#{first}?ref=#{sha}"

    case get.(path) do
      {:ok, %{"encoding" => "base64", "content" => encoded}}
      when is_binary(encoded) and byte_size(encoded) <= 1_500_000 ->
        {path, decode(encoded)}

      {:error, :not_found} when rest != [] ->
        file(rest, sha, get)

      {:error, :not_found} ->
        {path, {:ok, :absent}}

      {:error, _} = error ->
        {path, error}

      _ ->
        {path, {:error, :invalid_file}}
    end
  end

  defp decode(encoded) do
    case Base.decode64(encoded, ignore: :whitespace) do
      {:ok, text} -> if String.valid?(text), do: {:ok, text}, else: {:error, :invalid_file}
      :error -> {:error, :invalid_file}
    end
  end

  defp rulesets({:ok, sets}, get) when is_list(sets) do
    values =
      for %{"target" => "tag", "enforcement" => "active", "id" => id} <- sets, is_integer(id) do
        case get.("/rulesets/#{id}") do
          {:ok, %{"id" => ^id} = data} -> data
          _ -> nil
        end
      end

    {:ok, values}
  end

  defp rulesets(_, _), do: {:error, :missing_rulesets}

  defp derived(data, params, opts, reader) do
    shared = shared_release(data, reader)
    data = Map.put(data, :shared_release_yaml, shared)

    ctx = %{
      fetch: &Map.get(data, &1),
      params: params,
      rulesets: data[:rulesets],
      protection: data[:protection],
      branch: data[:branch],
      rules: data[:rules]
    }

    custom = %{
      "repo.identity" => identity(data[:repo], params.branch, opts[:github]),
      "repo.hexdocs" => homepage(data[:repo], opts),
      "repo.license" => license(data[:repo], opts[:license]),
      "repo.elixir_topic" => topic(data[:repo], opts[:topic] || "elixir"),
      "ci.main_run" => run(data[:run], params),
      "ci.required_checks" => checks(data[:checks], params),
      "release.version_match" => version(data[:mix_exs], data[:latest_release])
    }

    custom |> Map.merge(Protection.branch(ctx)) |> Map.merge(Workflows.collect(ctx))
  end

  defp shared_release(%{release_yaml: text} = data, reader) when is_binary(text) do
    if Map.has_key?(data, :release_verification) or Map.has_key?(data, :environments) do
      with %{"jobs" => %{"release" => %{"uses" => ref}}} <- Document.read(text),
           [_, repo, workflow, sha] <-
             Regex.run(
               ~r|\A([\w.-]+/[\w.-]+)/(\.github/workflows/[\w.-]+\.ya?ml)@([0-9a-f]{40})\z|,
               ref
             ),
           {_, {:ok, content}} <- file([workflow], sha, &reader.("repos/" <> repo <> &1)) do
        content
      else
        _ -> nil
      end
    end
  end

  defp shared_release(_, _), do: nil

  defp identity(
         %{
           "full_name" => repo,
           "default_branch" => branch,
           "visibility" => vis,
           "archived" => archived,
           "disabled" => disabled
         },
         expected,
         name
       ),
       do: {repo, branch, vis, archived, disabled} == {name, expected, "public", false, false}

  defp identity(_, _, _), do: nil

  defp license(%{"license" => %{"spdx_id" => id}}, expected) when is_binary(expected),
    do: id == expected

  defp license(data, _), do: Settings.value("github.repo.license", data)

  defp topic(%{"topics" => values}, name) when is_list(values), do: name in values
  defp topic(_, _), do: nil

  defp homepage(%{"homepage" => home}, opts),
    do: home == (opts[:homepage] || "https://hexdocs.pm/" <> Path.basename(opts[:github]))

  defp homepage(_, _), do: nil

  defp run(
         %{
           "workflow_runs" => [
             %{
               "head_sha" => sha,
               "head_branch" => branch,
               "event" => "push",
               "path" => ".github/workflows/ci.yml",
               "status" => "completed",
               "conclusion" => result
             }
             | _
           ]
         },
         %{sha: sha, branch: branch}
       )
       when is_binary(result), do: result

  defp run(_, _), do: nil

  defp checks(%{"check_runs" => runs}, p) when is_list(runs) do
    results =
      for %{
            "name" => name,
            "app" => %{"id" => app},
            "head_sha" => sha,
            "status" => "completed",
            "conclusion" => conclusion
          } <- runs,
          app == p.app_id and sha == p.sha and is_binary(conclusion),
          into: %{},
          do: {name, conclusion == "success"}

    if Enum.all?(p.required_checks, &Map.has_key?(results, &1)),
      do: Enum.all?(p.required_checks, &results[&1])
  end

  defp checks(_, _), do: nil

  # Read literal project versions without executing remote code or interning its identifiers.
  defp version(mix, %{"tag_name" => tag}) when is_binary(mix) and is_binary(tag) do
    with {:ok, ast} <-
           Code.string_to_quoted(mix, static_atoms_encoder: &identifier/2, emit_warnings: false),
         [fields] <-
           for({:def, _, [{:project, _, _}, [do: fields]]} <- Macro.prewalker(ast), do: fields),
         true <- Keyword.keyword?(fields),
         value when is_binary(value) <- literal_version(fields[:version], ast),
         {:ok, _} <- Version.parse(value) do
      tag in [value, "v" <> value]
    else
      _ -> nil
    end
  end

  defp version(_, _), do: nil

  defp identifier(name, _) when name in ~w(def project do version),
    do: {:ok, String.to_existing_atom(name)}

  defp identifier(_, _), do: {:ok, :ignored}

  defp literal_version({:@, _, [{:version, _, _}]}, ast) do
    case for({:@, _, [{:version, _, [value]}]} <- Macro.prewalker(ast), do: value) do
      [literal] -> literal
      _ -> nil
    end
  end

  defp literal_version(value, _), do: value

  defp reading(key, value, reads, sha) do
    failure = Enum.find(reads, &match?({_, {:error, _}}, &1))
    {path, _} = failure || hd(reads)
    evidence = %{source: path, sha: sha, sources: Enum.map(reads, &elem(&1, 0))}

    if is_nil(value) and failure != nil do
      {_, {:error, reason}} = failure
      {%{}, errors: %{key => reason}, evidence: %{key => evidence}}
    else
      {%{key => value}, evidence: %{key => evidence}}
    end
  end
end
