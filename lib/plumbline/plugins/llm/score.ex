defmodule Plumbline.Plugins.LLM.Score do
  @moduledoc false
  alias Plumbline.Evidence
  alias Plumbline.Plugins.LLM.Trials
  alias Plumbline.Plugins.Mix.Test.Events

  @script """
  if File.exists?("answer.ex") do
    try do
      Code.compile_file("answer.ex")
    rescue
      error in [CompileError, SyntaxError, TokenMissingError, MismatchedDelimiterError] ->
        IO.puts("PLUMBLINE_COMPILE " <> Exception.message(error))
        System.halt(2)
    end
  end
  ExUnit.start(autorun: false, formatters: [Plumbline.Plugins.Mix.Test.Events], seed: 0, timeout: 3000)
  Code.require_file("acceptance_test.exs")
  %{total: total, failures: failed, skipped: 0, excluded: 0} = ExUnit.run()
  System.halt(if total > 0 and failed == 0, do: 0, else: 1)
  """

  @doc "Run one trusted reference or reviewed answer in a disposable BEAM."
  @spec evaluate(map(), :reference | String.t()) :: map() | {:compilation, String.t()}
  def evaluate(target, answer) do
    Trials.temporary(fn dir ->
      File.cp!(target.tests, Path.join(dir, "acceptance_test.exs"))
      prepare(dir, target, answer)
      paths = Path.join(Mix.Project.build_path(), "lib/*/ebin")

      spec = %{
        executable: "elixir",
        argv: ["--erl", "+S 2:2", "-pa", paths, "-e", @script],
        cwd: dir,
        env_mode: :replace,
        env: %{
          "PATH" => System.fetch_env!("PATH"),
          "HOME" => dir,
          "TMPDIR" => dir,
          "LANG" => "en_US.UTF-8",
          "ERL_CRASH_DUMP" => "/dev/null"
        },
        runtime_timeout_ms: 15_000
      }

      spec |> Trials.run() |> results!(target.scenarios)
    end)
  end

  defp prepare(dir, target, :reference) do
    File.cp!(Path.join(target.dir, "reference.ex"), Path.join(dir, "reference.ex"))
  end

  defp prepare(dir, _, code) do
    File.write!(Path.join(dir, "answer.ex"), code)
  end

  @doc "Score each saved reply once. Old prompts are useful for diagnosis only."
  @spec replay(map(), Path.t(), function()) :: map()
  def replay(target, dir, evaluate) do
    key = Evidence.eval_key(target)
    plan = Trials.plan(Trials.prompts(target))

    rows = Enum.map(plan, &score(&1, Trials.path(dir, &1), evaluate))

    current =
      Enum.zip(rows, plan)
      |> Enum.all?(fn {row, expected} ->
        row["prompt_sha256"] == expected["prompt_sha256"] and valid?(row, target.scenarios)
      end)

    if Evidence.eval_key(target) != key, do: Mix.raise("Eval inputs changed while scoring.")

    report = %{
      fingerprint: key,
      trials: rows,
      current: current,
      prompt: target.prompt,
      complete: Enum.count(rows, &complete?/1),
      target: target.name,
      directory: Path.expand(dir),
      task_sha256: Trials.hash(File.read!(target.task)),
      tests_sha256: Trials.hash(File.read!(target.tests))
    }

    if current, do: save(Evidence.llm(target.name, target.prompt), report)
    report
  end

  @doc "Check that all named scenarios returned a verdict."
  @spec valid?(map(), [String.t()]) :: boolean()
  def valid?(%{"results" => results} = row, scenarios) when is_map(results) do
    is_nil(row["error"]) and map_size(results) == length(scenarios) and
      Enum.all?(scenarios, &is_boolean(results[&1]))
  end

  def valid?(_, _), do: false

  @doc "Count an implementation only if all its scenarios passed."
  @spec complete?(map()) :: boolean()
  def complete?(%{"results" => results}) when map_size(results) > 0,
    do: Enum.all?(Map.values(results))

  def complete?(_), do: false

  defp score(trial, path, evaluate) do
    case JSON.decode!(File.read!(path)) do
      %{"status" => status} when status in ~w(started unavailable) ->
        failure(trial, "infrastructure", "No complete reply in #{path}.")

      data ->
        code = answer!(data, trial, path)
        models = Enum.sort(Map.keys(data["modelUsage"] || %{}))
        row = Map.merge(trial, Map.take(data, ~w(prompt_sha256 session)))
        judge(Map.put(row, "models", models), code, evaluate)
    end
  rescue
    error in [File.Error, JSON.DecodeError] ->
      failure(trial, "infrastructure", Exception.message(error))
  end

  defp judge(row, code, evaluate) do
    case evaluate.(code) do
      {:compilation, reason} -> failure(row, "compilation", reason)
      results -> Map.put(row, "results", results)
    end
  rescue
    error in Mix.Error -> failure(row, "infrastructure", Exception.message(error))
  end

  defp failure(row, kind, reason), do: Map.merge(row, %{"error" => kind, "reason" => reason})

  @doc "Replace one completed eval report atomically."
  @spec save(Path.t(), map()) :: :ok
  def save(path, report) do
    File.mkdir_p!(Path.dirname(path))
    temp = path <> ".#{System.pid()}.tmp"
    File.write!(temp, JSON.encode!(report))
    File.rename!(temp, path)
  end

  defp answer!(data, trial, path) do
    if is_map(data) and data["prompt"] != trial["prompt"],
      do: Mix.raise("Prompt mismatch in #{path}. Expected #{trial["prompt"] || "task.txt"}.")

    with %{"exit" => 0, "status" => status, "result" => reply, "prompt_sha256" => hash}
         when is_binary(reply) and is_binary(hash) <- data,
         true <- status == "ok" or (status == "exited" and data["is_error"] == false),
         true <-
           Map.take(data, ~w(index model context)) == Map.take(trial, ~w(index model context)),
         [[_, code]] <- Regex.scan(~r/```elixir[ \t]*\r?\n(.*?)\r?\n```/s, reply) do
      code <> "\n"
    else
      _ -> Mix.raise("Missing or invalid trial in #{path}. Expected one Elixir block.")
    end
  end

  @doc "Require a complete ExUnit event stream that agrees with the child exit code."
  @spec results!({binary(), integer()}, [String.t()]) :: map() | {:compilation, String.t()}
  def results!({"PLUMBLINE_COMPILE " <> reason, 2}, _), do: {:compilation, String.trim(reason)}

  def results!({output, exit}, scenarios) do
    with {:ok, cases} <- Events.read(output),
         true <- cases != [] and length(cases) == length(scenarios),
         true <- Enum.all?(cases, &(&1["outcome"] in ~w(passed failed))),
         results =
           Map.new(
             cases,
             &{String.replace_prefix(&1["name"], "test ", ""), &1["outcome"] == "passed"}
           ),
         true <- Enum.sort(Map.keys(results)) == Enum.sort(scenarios),
         true <- exit == if(Enum.all?(Map.values(results)), do: 0, else: 1) do
      results
    else
      _ -> Mix.raise("Incomplete eval (exit #{exit}). #{String.slice(output, 0, 500)}")
    end
  end
end
