defmodule Plumbline.Evidence do
  @moduledoc false
  alias Plumbline.Config
  alias Plumbline.Plugins.{Inventory, Mutation}

  @doc "Locate the evidence directory in the invoking Mix project's manifest."
  @spec directory() :: Path.t()
  def directory, do: Path.join(Mix.Project.manifest_path(), "plumbline")

  @doc "Locate review decisions for this project and Mix environment."
  @spec findings() :: Path.t()
  def findings, do: Path.join(directory(), "findings.json")

  @doc "Return the path of the latest explicit mutation run for a named target."
  @spec mutation(String.t()) :: Path.t()
  def mutation(name), do: Path.join([directory(), "mutations", "#{name}.json"])

  @doc "Locate the latest scored trials for one consumer task."
  @spec llm(String.t(), String.t() | nil) :: Path.t()
  def llm(name, prompt \\ nil)
  def llm(name, nil), do: Path.join([directory(), "llm", "#{name}.json"])
  def llm(name, prompt), do: Path.join([directory(), "llm", name, "#{prompt}.json"])

  @doc """
  Return the full assessment before climb limits its recommendations.

  Reuse a saved report only when requested and all local inputs still match.
  Otherwise call `assess` and save the result, including failed checks.
  """
  @spec report(Plumbline.Standard.t(), boolean(), (-> map())) :: map()
  @spec report(Plumbline.Standard.t(), boolean(), (-> map()), boolean() | nil) :: map()
  def report(standard, reuse?, assess, progress \\ false) do
    path = Path.join(directory(), "assessment.json")
    key = fingerprint(standard)
    cached = if reuse? and is_binary(key), do: read(path, key)

    if progress && reuse? do
      message =
        cond do
          cached -> "Reusing saved assessment."
          is_nil(key) -> "Running a fresh assessment. Some inputs cannot be cached."
          true -> "Running a fresh assessment. No matching report."
        end

      IO.puts(:stderr, message)
    end

    cached || begin_assessment(path, key, standard, assess, progress)
  end

  defp begin_assessment(path, key, standard, assess, progress) do
    report = assess.()
    # Never associate a result with inputs that changed while its commands ran.
    stable = if key && key == fingerprint(standard), do: key

    if progress && is_nil(stable) do
      reason = if key, do: "inputs changed during assessment", else: cache_reason(standard)
      IO.puts(:stderr, "Climb will need a fresh assessment. #{reason}.")
    end

    save(path, stable, report)
  end

  defp save(path, key, report) do
    temp = path <> ".#{System.pid()}.tmp"
    data = JSON.encode!(%{fingerprint: key, report: report})

    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- File.write(temp, data),
         :ok <- File.rename(temp, path) do
      :ok
    else
      {:error, reason} ->
        File.rm(temp)
        IO.puts(:stderr, "Cannot save #{path}. #{:file.format_error(reason)}")
    end

    report
  end

  defp read(path, key) do
    with {:ok, json} <- File.read(path),
         {:ok, %{"fingerprint" => ^key, "report" => report}} <- JSON.decode(json),
         %{
           "passed" => passed,
           "checks" => checks,
           "gaps" => gaps,
           "summary" => %{"total" => total}
         } <- report,
         true <-
           is_boolean(passed) and is_list(checks) and is_list(gaps),
         true <- Enum.all?(checks, &match?(%{"id" => _, "status" => _, "evidence" => _}, &1)),
         ^total <- Enum.count(checks, &(&1["review"] != true)),
         true <- valid_reviews?(report, length(checks) - total),
         true <- Enum.all?(gaps, &valid_gap?/1) do
      report
    else
      _ -> nil
    end
  end

  defp valid_reviews?(%{"breakdown" => %{"reviews" => %{"total" => n}}}, n), do: true
  defp valid_reviews?(report, 0), do: not Map.has_key?(report, "breakdown")
  defp valid_reviews?(_, _), do: false

  defp valid_gap?(%{"id" => _, "next_step" => _, "verify" => args, "prompt" => prompt} = gap) do
    valid = match?([_ | _], args) or (args == [] and gap["verification"] in ["human", "evidence"])
    valid and is_binary(prompt) and prompt != ""
  end

  defp valid_gap?(_), do: false

  defp cache_reason(standard) do
    local = local_providers()

    case Enum.find(standard.checks, &(not Config.local?(&1, local))) do
      nil -> "An input could not be read"
      check -> "Cannot establish local freshness for #{check.id}"
    end
  end

  # This opt-in only permits report reuse. It does not authorize a provider in a live climb.
  defp local_providers do
    for provider <- Mix.Project.config()[:plumbline_cache] || [],
        is_atom(provider),
        do: inspect(provider)
  end

  defp fingerprint(standard) do
    local = local_providers()

    if Enum.all?(standard.checks, &Config.local?(&1, local)) do
      context =
        {File.cwd!(), Mix.Project.config()[:app], Mix.env(), Mix.target(), System.version(),
         System.otp_release(), toolchain_env()}

      files = file_hashes(standard)

      providers =
        for %{metadata: %{provider: {module, _}}} <- standard.checks,
            inspect(module) in local,
            uniq: true,
            do: {module, module.module_info(:md5)}

      {11, context, standard, providers, files}
      |> :erlang.term_to_binary([:deterministic])
      |> :erlang.md5()
      |> Base.encode16()
    end
  rescue
    File.Error -> nil
  end

  # Hashing every variable would prevent reuse: some sandboxes change one per command.
  defp toolchain_env do
    prefixes = ~w(MIX_ ERL_ ELIXIR_ HEX_ REBAR ASDF_ MISE_ ELAN LEAN LC_)

    System.get_env()
    |> Enum.filter(fn {name, _} ->
      name in ~w(PATH LANG) or String.starts_with?(name, prefixes)
    end)
    |> Enum.sort()
  end

  @doc "Identify local inputs shared by native test runs and assessments."
  @spec project_key() :: String.t()
  def project_key do
    {File.cwd!(), Mix.target(), System.version(), System.otp_release(),
     file_hashes(%{checks: []})}
    |> :erlang.term_to_binary()
    |> :erlang.md5()
    |> Base.encode16()
  end

  @doc "Fingerprint the consumer code, prompt inputs and this task’s acceptance suite."
  @spec eval_key(map()) :: String.t()
  def eval_key(target) do
    inputs = [target.tests, target.task, Path.join(target.dir, "reference.ex")]

    paths =
      inputs ++
        ~w(mix.exs mix.lock README.md usage-rules.md) ++
        source_files() ++ Path.wildcard("priv/**/*")

    {File.cwd!(), Mix.target(), System.version(), System.otp_release(), hashes(paths)}
    |> :erlang.term_to_binary()
    |> :erlang.md5()
    |> Base.encode16()
  end

  @doc "Identify project sources that can change a mutation or assessment."
  @spec source_files() :: [Path.t()]
  def source_files do
    config = Mix.Project.config()

    roots =
      ~w(lib src config test/support) ++
        List.wrap(config[:elixirc_paths]) ++ List.wrap(config[:erlc_paths])

    paths =
      for root <- Enum.uniq(roots),
          path <- Path.wildcard(Path.join(root, "**/*.{ex,exs,erl,hrl}")),
          do: path

    # A local path dependency can change without a mix.lock change.
    local =
      for dep <- config[:deps] || [],
          opts = elem(dep, tuple_size(dep) - 1),
          is_list(opts),
          root = opts[:path],
          pattern <- ["mix.exs", "{lib,src}/**/*.{ex,erl,hrl}"],
          file <- Path.wildcard(Path.join(root, pattern)),
          do: file

    Enum.filter(
      [config[:lockfile], config[:config_path] | paths ++ local],
      &(is_binary(&1) and File.regular?(&1))
    )
  end

  defp file_hashes(standard) do
    reports =
      for %{metadata: %{provider: {Mutation, opts}}} <- standard.checks,
          name <- Mutation.targets(opts),
          do: mutation(name)

    evals =
      for %{metadata: %{provider: {Plumbline.Plugins.LLM, opts}}} <- standard.checks,
          do: llm(opts[:target])

    evals = if evals == [], do: [], else: [findings() | evals]

    paths =
      ~w(* {lib,src,config,test,features,priv,guides,docs,examples,bench,checks,tools,.github}/**/*)
      |> Enum.flat_map(&Path.wildcard(&1, match_dot: true))

    tests =
      for dir <- List.wrap(Mix.Project.config()[:test_paths]),
          file <- Path.wildcard(Path.join(dir, "**/*")),
          do: file

    pages = for [_, path, _] <- Inventory.links(), Inventory.page?(path), do: path

    hashes(paths ++ reports ++ evals ++ pages ++ source_files() ++ tests)
  end

  defp hashes(paths) do
    paths
    |> Enum.uniq()
    |> Enum.reject(&String.starts_with?(&1, "priv/plts/"))
    |> Enum.filter(&File.regular?/1)
    |> Enum.sort()
    |> Enum.map(&{&1, :erlang.md5(File.read!(&1))})
  end
end
