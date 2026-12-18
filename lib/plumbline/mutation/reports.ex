defmodule Plumbline.Mutation.Reports do
  @moduledoc "Bind complete mutation results to the project inputs. Keep focused runs separate."

  alias Plumbline.Digest
  alias Plumbline.Mutation

  @root "cover/plumbline/challenges"
  @version Mix.Project.config()[:version]
  @engines [
    __MODULE__,
    Mutation,
    Mutation.Subject,
    Mutation.Collector,
    Mutation.Suite,
    Mutation.Controls,
    Mutation.Reach,
    Mutation.Source,
    Mutation.Worker,
    Mutation.Mutator,
    Mutation.Operators,
    Mutation.Mutant,
    Mutation.Matrix,
    Mutation.Reviews
  ]

  @doc "Verify the counts, group, proof inventory and execution options returned by a worker."
  @spec validate(map(), map()) :: :ok | :error
  def validate(
        %{
          "mutants" => [_ | _] = rows,
          "tests" => tests,
          "baseline" => %{"tests" => size},
          "obligations" => ids,
          "survivors" => survivors,
          "summary" => counts,
          "problems" => problems
        } = report,
        group
      )
      when is_map(tests) and is_map(ids) and is_map(counts) and is_list(survivors) and
             is_list(problems) do
    keys = ~w(component modules seed timeout_ms macros callers)

    checks = [
      Map.take(report, keys) == Map.take(group, keys),
      selected?(report, group),
      Enum.sort(Map.keys(ids)) == Enum.sort(group["ids"]),
      size == map_size(tests),
      same_proofs?(tests, group["tests"]),
      Mutation.Triage.valid?(report, group),
      report["fail_fast"] == false,
      counts["partial"] == 0,
      length(rows) == counts["mutants"],
      valid_counts?(rows, counts),
      valid_reviews?(rows, survivors, problems, counts),
      match?({:ok, _}, summary(Map.delete(report, "selection")))
    ]

    if Enum.all?(checks), do: :ok, else: :error
  end

  def validate(_, _), do: :error

  defp selected?(report, %{"limited" => false}), do: not Map.has_key?(report, "selection")

  defp selected?(report, group) do
    report["selection"] == Map.take(group, ~w(only modules)) and
      (group["only"] == [] or
         Enum.sort(group["only"]) == Enum.sort(Enum.map(report["mutants"], & &1["id"])))
  end

  defp same_proofs?(tests, expected) do
    map_size(tests) == map_size(expected) and
      Enum.all?(tests, fn
        {key, %{"module" => mod, "name" => name} = row} when is_binary(mod) and is_binary(name) ->
          key == mod <> ":" <> name and
            Map.take(row, ~w(file line obligations)) == expected[mod <> "." <> name]

        _ ->
          false
      end)
  end

  defp valid_counts?(rows, counts) do
    outcomes = Enum.frequencies_by(rows, & &1["verdict"])

    expected = %{
      "killed" => counts["killed"],
      "survived" => counts["survived"],
      "timeout" => counts["timeouts"],
      "invalid" => counts["invalid"]
    }

    ids = Enum.map(rows, & &1["id"])

    Enum.all?(ids, &is_binary/1) and Enum.uniq(ids) == ids and
      outcomes == Map.reject(expected, fn {_, value} -> value == 0 end)
  end

  # A missing review must not turn an unresolved challenge into a pass.
  defp valid_reviews?(rows, survivors, problems, counts) do
    expected = for row <- rows, row["verdict"] in ~w(timeout survived), do: row["id"]
    pending = Enum.count(survivors, &is_nil(&1["sort"]))

    expected == Enum.map(survivors, & &1["id"]) and
      counts["unsorted"] == pending and counts["annotated"] == length(survivors) - pending and
      length(problems) >= pending
  end

  @doc "Locate the full evidence, including independent test failures for each survivor."
  @spec path(map()) :: Path.t()
  def path(report) do
    dir = if report["selection"], do: Path.join(@root, "focused"), else: @root
    Path.join(dir, report["component"] <> ".json")
  end

  @doc "Save one report atomically. Fingerprint both the project and the engine implementation."
  @spec save!(map(), String.t()) :: Path.t()
  def save!(report, fingerprint) do
    path = path(report)
    if Path.safe_relative(path) != {:ok, path}, do: Mix.raise("Unsafe report path.")

    body =
      Map.merge(report, %{
        "plumbline" => @version,
        "inputs" => identity(fingerprint),
        "challenge_set" => challenge_set(report)
      })

    contents = JSON.encode!(Map.put(body, "digest", Digest.hash(body)))
    tmp = path <> "." <> Base.url_encode64(:crypto.strong_rand_bytes(12))
    File.mkdir_p!(Path.dirname(path))

    try do
      File.write!(tmp, contents, [:exclusive])
      File.rename!(tmp, path)
    after
      File.rm(tmp)
    end

    path
  end

  defp identity(fingerprint) do
    revisions = for mod <- @engines, do: {mod, mod.module_info(:md5)}
    Digest.hash({fingerprint, @version, revisions})
  end

  # Compare runs across proof edits. Never use this key to recover a saved pass.
  defp challenge_set(report) do
    options = Map.take(report, ~w(component modules selection seed timeout_ms macros callers))
    controls = get_in(report, ["controls", "files"]) || []
    sources = Digest.files(report["files"] ++ report["callers"] ++ controls)
    changes = for m <- report["mutants"], do: Map.take(m, ~w(id at operator from to))
    identity({options, sources, controls, changes})
  end

  @doc "Read an intact report for this revision. Prefer a complete run over a module selection."
  @spec current(String.t(), String.t()) :: {:ok, map()} | :unverified | :unmeasured
  def current(name, fingerprint) do
    expected = identity(fingerprint)
    full = Path.join(@root, name <> ".json")
    focused = Path.join([@root, "focused", name <> ".json"])

    with true <- Regex.match?(~r/^[A-Za-z0-9_][A-Za-z0-9_.-]*\z/, name),
         {:ok, report} <- load(full, name, expected),
         false <- Map.has_key?(report, "selection") do
      {:ok, report}
    else
      false -> :unverified
      _ -> focused(focused, name, expected, File.exists?(full))
    end
  end

  defp focused(path, name, expected, previous?) do
    case load(path, name, expected) do
      {:ok, %{"selection" => %{"only" => [], "modules" => [_ | _]}} = report} ->
        {:ok, report}

      {:error, :enoent} when not previous? ->
        :unmeasured

      _ ->
        :unverified
    end
  end

  defp load(path, name, expected) do
    with {:ok, text} <- File.read(path),
         {:ok,
          %{
            "component" => ^name,
            "verified_original" => true,
            "inputs" => ^expected,
            "fail_fast" => false,
            "summary" => %{"partial" => 0}
          } = report} <- JSON.decode(text),
         true <- Digest.hash(Map.delete(report, "digest")) == report["digest"] do
      {:ok, report}
    else
      {:error, :enoent} -> {:error, :enoent}
      _ -> :error
    end
  end

  @doc "Show only saved results that match the current project and engine."
  @spec preview(function(), [String.t()]) :: String.t()
  def preview(fingerprint, shown \\ []) do
    paths = Path.wildcard(@root <> "/*.json")

    case Enum.reject(paths, &(Path.basename(&1, ".json") in shown)) do
      [] ->
        ""

      paths ->
        expected = identity(fingerprint.())
        lines = paths |> Enum.map(&read(&1, expected)) |> Enum.uniq()
        "\n\nMutation challenges\n" <> Enum.join(lines, "\n")
    end
  end

  defp read(path, expected) do
    name = Path.basename(path, ".json")

    with {:ok, report} <- load(path, name, expected),
         false <- Map.has_key?(report, "selection"),
         {:ok, result} <- summary(report) do
      "  #{name} · #{result}"
    else
      _ -> "  Stale or invalid report. Run mix plumbline.challenge again."
    end
  end

  defp next_action(%{"reach" => _, "problems" => [_, _ | _] = problems}, _),
    do: "\n    #{length(problems)} to review. Check the rule and the report before adding tests."

  defp next_action(%{"problems" => [first | _] = problems}, _) when is_binary(first),
    do: "\n    #{length(problems)} to review. #{first}"

  defp next_action(%{"problems" => []}, _), do: ""
  defp next_action(_, survivors), do: example(survivors)

  @doc "Show the result and where to find exact changes, tests and decisions."
  @spec describe(map(), Path.t()) :: String.t()
  def describe(report, path) do
    {scope, display} =
      if report["selection"],
        do: {"Focused · ", report |> Map.delete("selection") |> Map.put("obligations", %{})},
        else: {"", report}

    {:ok, text} = summary(display)
    "#{scope}#{text}\n  #{path}"
  end

  @doc "Summarize the common matrix fields, including historical Covenant reports."
  @spec summary(map()) :: {:ok, String.t()} | :error
  def summary(%{"fail_fast" => true}), do: incomplete()
  def summary(%{"selection" => _}), do: incomplete()

  def summary(
        %{
          "fail_fast" => false,
          "summary" => %{
            "partial" => 0,
            "killed" => kills,
            "survived" => alive,
            "timeouts" => timeouts,
            "invalid" => invalid,
            "mutants" => total
          },
          "obligations" => obligations,
          "survivors" => survivors
        } = report
      )
      when is_map(obligations) and is_list(survivors) do
    counts = [kills, alive, timeouts, invalid]

    with true <- Enum.all?(counts, &(is_integer(&1) and &1 >= 0)),
         ^total <- Enum.sum(counts),
         true <- length(survivors) == alive + timeouts,
         true <- Enum.all?(obligations, &valid_credit?/1) do
      text = "#{kills} killed, #{alive} survived, #{timeouts} timed out, #{invalid} invalid"
      {:ok, text <> gaps(obligations) <> next_action(report, survivors)}
    end
  end

  def summary(_), do: :error

  defp incomplete,
    do: {:ok, "limited run. Rerun without --only or --fail-fast for obligation credit."}

  defp valid_credit?({_, %{"killed" => n}}) when is_integer(n) and n >= 0, do: true
  defp valid_credit?(_), do: false

  defp gaps(obligations) do
    ids = for {id, %{"killed" => 0}} <- obligations, do: id

    case Enum.sort(ids) do
      [] -> ""
      sorted -> "\n    No kills credited to " <> Enum.map_join(sorted, ", ", &inspect/1)
    end
  end

  defp example(survivors) do
    Enum.find_value(survivors, "", fn
      %{"sort" => nil, "verdict" => "survived", "at" => at, "mutation" => change}
      when is_binary(at) and is_binary(change) ->
        "\n    Review survivor at #{inspect(at)} · #{inspect(change)}"

      _ ->
        nil
    end)
  end
end
