defmodule Plumbline.Mutation.Suite do
  @moduledoc "Run the selected proofs or a separate set of control files with exact test identities."

  alias Plumbline.Mutation.{Collector, Controls}

  @doc "Respect the project's test helper, including its include and exclude settings."
  @spec open!(map(), module()) :: map()
  def open!(subject, unit) do
    unit.start(autorun: false, formatters: [])

    for path <- Mix.Project.config()[:test_paths] || ["test"],
        file = Path.join(path, "test_helper.exs"),
        File.regular?(file),
        do: Code.require_file(file)

    tests = subject["tests"]
    files = tests |> Map.values() |> Enum.map(& &1["file"]) |> Enum.uniq() |> Enum.sort()
    modules = load!(files)

    selected =
      for mod <- modules,
          test <- mod.__ex_unit__().tests,
          Map.has_key?(tests, "#{inspect(mod)}.#{test.name}"),
          into: MapSet.new(),
          do: {mod, test.name}

    if MapSet.size(selected) != map_size(tests) or map_size(tests) == 0,
      do: Mix.raise("The worker did not find all selected tests.")

    configure(subject, unit, selected)
    %{unit: unit, modules: modules, files: files, tests: tests, ids: subject["ids"]}
  end

  @doc "Load every control after the proofs finish. Keep the helper's exclusions in effect."
  @spec controls!(map(), module()) :: map()
  def controls!(subject, unit) do
    files = Enum.sort(subject["controls"])
    modules = load!(files)
    tests = Controls.inventory!(modules, files, subject["tests"])
    configure(subject, unit, nil)
    %{unit: unit, modules: modules, files: files, tests: tests, ids: :controls}
  end

  defp configure(subject, unit, selected) do
    unit.configure(
      autorun: false,
      formatters: [Collector],
      seed: subject["seed"],
      timeout: subject["timeout_ms"],
      capture_log: true,
      max_failures: :infinity,
      only_test_ids: selected
    )
  end

  defp load!(files) do
    for file <- files,
        {mod, _} <- Code.compile_file(file),
        function_exported?(mod, :__ex_unit__, 0),
        do: mod
  end

  @doc "Reload test expansions when a macro changes. Reject a changed set of proof modules."
  @spec reload!(map()) :: :ok | {:error, String.t()}
  def reload!(suite) do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)

    try do
      if Enum.sort(load!(suite.files)) != Enum.sort(suite.modules),
        do: Mix.raise("Test modules changed during macro expansion.")

      :ok
    rescue
      _error in [CompileError, ArgumentError] ->
        {:error, "Cannot compile the proof against this macro."}
    after
      Code.put_compiler_option(:ignore_module_conflict, previous)
    end
  end

  @doc "Require the original to pass completely, both before and after a campaign."
  @spec verify!(map()) :: map()
  def verify!(suite) do
    {tests, outcomes} = run!(suite)

    if Enum.any?(outcomes, fn {_, state} -> state != :passed end),
      do: Mix.raise("The original failed a selected test. Discard the run.")

    tests
  end

  @doc "Run ExUnit with complete attribution and reject missing or excluded tests."
  @spec run!(map()) :: {map(), map()}
  def run!(suite) do
    ref = make_ref()
    suite.unit.configure(plumbline_sink: {self(), ref})
    result = suite.unit.run(suite.modules)

    receive do
      {^ref, entries} -> validate!(suite, entries, result)
    after
      1000 -> Mix.raise("Incomplete ExUnit results. Discard the run.")
    end
  end

  @doc "Validate each event against the test inventory for this suite."
  @spec validate!(map(), [tuple()], map()) :: {map(), map()}
  def validate!(suite, entries, result) do
    tests = Map.new(entries, fn {key, data, _} -> {key, bind!(key, data, suite)} end)
    outcomes = Map.new(entries, fn {key, _, status} -> {key, status} end)

    unless length(entries) == map_size(tests) and map_size(tests) == map_size(suite.tests) and
             result.total == length(entries) and :incomplete not in Map.values(outcomes) and
             result.failures == Enum.count(outcomes, fn {_, state} -> state != :passed end),
           do: Mix.raise("Incomplete or inconsistent test results. Discard the run.")

    {tests, outcomes}
  end

  defp bind!(key, data, %{ids: :controls, tests: tests}) do
    if tests[key] != data,
      do: Mix.raise("The identity of control #{key} changed. Discard the run.")

    data
  end

  defp bind!(_key, data, suite) do
    id = data["module"] <> "." <> data["name"]
    ids = Enum.filter(data["obligations"], &(&1 in suite.ids))
    row = Map.put(data, "obligations", Enum.sort(ids))

    if Map.take(row, ~w(file line obligations)) != suite.tests[id],
      do: Mix.raise("The identity or obligation of #{id} changed. Discard the run.")

    row
  end
end
