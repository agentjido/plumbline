defmodule Plumbline.Practices do
  @moduledoc "Check package artifacts and match actual ExUnit results to each required item."

  alias Plumbline.API
  alias Plumbline.Inventory
  alias Plumbline.PackageRules
  alias Plumbline.Standards

  @hints %{
    api:
      "Review the public_api diff in test/plumbline. Restore missing contracts or declarations.",
    examples:
      "Add a passing @tag :example test under each numbered lesson or its test/examples mirror.",
    usage_rules:
      "Add a title and a populated section to usage-rules.md and include it in mix.exs package files.",
    components:
      "List each required name once in components.md with ownership text and a local Markdown page.",
    obligations:
      "Pair each ### ID and - **must:** statement with a passing @tag obligation: ID test in test/contracts.",
    performance:
      "Run separate @tag :load and @tag :bench tests under test/perf. Check their workload and limits."
  }

  @doc "Resolve a step by its stable name without converting user input to atoms."
  @spec resolve(String.t()) :: atom()
  def resolve(name) do
    Enum.find(Keyword.keys(Standards.practices()), &(to_string(&1) == name)) ||
      Mix.raise(
        "Unknown step #{name}. Choose api, examples, usage_rules, components, obligations or performance."
      )
  end

  @doc "Return a stable diagnostic row for each independent step."
  @spec rows(list(), atom(), [String.t()]) :: [map()]
  def rows(plan, state, failures) do
    for {key, title} <- Standards.practices() do
      name = to_string(key)
      enabled = match?({_, _, {_, _}}, List.keyfind(plan, key, 0))

      status =
        cond do
          not enabled -> :off
          state != :measured -> :unverified
          name in failures -> :fail
          true -> :pass
        end

      %{step: name, title: title, status: status, run: "mix plumbline --only #{name} --agent"}
    end
  end

  @doc "Run an independent step and show its static or test evidence."
  @spec execute(atom(), [String.t()], boolean()) :: :ok
  def execute(key, ids, agent) do
    result = run(key, ids)

    evidence = if key in [:components, :usage_rules], do: "static", else: "#{result.tests} tests"

    message =
      if agent,
        do: JSON.encode!(result),
        else:
          Enum.join(
            ["#{result.step} #{result.status} · #{evidence}" | result.findings] ++
              List.wrap(result.hint),
            "\n"
          )

    Mix.shell().info(message)
    if result.status == :fail, do: Mix.raise("#{key} failed", exit_status: 1)
    :ok
  end

  @doc "Check one step and return sorted diagnostics plus its executed test count."
  @spec run(atom(), [String.t()], function()) :: map()
  def run(key, ids, command \\ &System.cmd/3)

  def run(:api, ids, command), do: run_api(nil, ids, command)

  def run(key, ids, command), do: result(key, assess(key, ids, command))

  @doc "Require a passing contract in each planned file and for each required module."
  @spec run_api([String.t()] | nil, [String.t()], function()) :: map()
  def run_api(planned, ids, command) do
    case API.discover() do
      {files, []} ->
        paths = planned || Enum.map(files, &elem(&1, 0))
        required = Enum.map(paths, &{:file, &1}) ++ Enum.map(ids, &{:module, &1})
        selection = {paths, ["plumbline_api"], required, []}
        result(:api, run_tests(:api, selection, command))

      {_, errors} ->
        result(:api, {errors, 0})
    end
  end

  defp result(key, {issues, count}) do
    %{
      step: to_string(key),
      status: if(issues == [], do: :pass, else: :fail),
      hint: if(issues != [], do: Map.fetch!(@hints, key)),
      findings: Enum.sort(Enum.uniq(issues)),
      tests: count
    }
  end

  defp assess(:components, ids, _), do: {Inventory.components(ids), 0}

  defp assess(:usage_rules, _, _) do
    files = Mix.Project.config()[:package][:files]

    problems =
      if is_nil(files), do: ["mix.exs declare package files including usage-rules.md"], else: []

    {problems ++ Inventory.usage(files), 0}
  end

  defp assess(key, ids, command), do: run_tests(key, selection(key, ids), command)

  defp run_tests(key, {paths, tags, required, problems}, command) do
    if paths == [] or required == [] do
      missing = Enum.map(required, &missing_test/1)
      {["#{key} no matching inputs" | problems ++ missing], 0}
    else
      args =
        ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents"] ++
          Enum.flat_map(tags, &["--only", &1]) ++ paths

      {output, exit_code} =
        command.("mix", args,
          env: [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}],
          stderr_to_stdout: true
        )

      {findings, count} = evaluate(key, required, tags, output, exit_code)
      {problems ++ findings, count}
    end
  end

  defp evaluate(key, required, tags, output, exit_code) do
    rows = for "PLUMBLINE_TEST " <> json <- String.split(output, "\n"), do: JSON.decode!(json)

    failures =
      for row <- rows,
          row["status"] != "pass",
          do: "#{row["file"]}:#{row["line"]} #{row["status"]} #{row["name"]}"

    diffs = for %{"diff" => diff} <- rows, is_binary(diff), do: diff
    passed = Enum.filter(rows, &(&1["status"] == "pass"))

    gaps =
      for item <- required,
          not Enum.any?(passed, &matches?(key, item, &1)),
          do: missing_test(item)

    errors =
      if exit_code != 0 or failures != [],
        do: ["inspect mix test " <> Enum.map_join(tags, " ", &("--only " <> &1))],
        else: []

    missing_suite =
      if key == :api and rows == [],
        do: ["No API test result. Check the project's test alias."],
        else: []

    {missing_suite ++ errors ++ failures ++ diffs ++ gaps, length(rows)}
  end

  defp selection(:examples, _) do
    lessons = PackageRules.lessons()

    paths =
      for lesson <- lessons,
          prefix <- ["", "test/"],
          dir = prefix <> lesson,
          Path.wildcard(dir <> "/**/*_test.exs") != [],
          do: dir

    {paths, ["example"], lessons, []}
  end

  defp selection(:performance, _) do
    paths = if File.dir?("test/perf"), do: ["test/perf"], else: []
    {paths, ["load", "bench"], ["load", "bench"], []}
  end

  defp selection(:obligations, ids) do
    files = Path.wildcard("test/contracts/**/*.obligations.md")
    entries = Enum.flat_map(files, &obligations/1)
    names = Enum.map(entries, &elem(&1, 0))
    problems = for {id, path, false} <- entries, do: "#{path} #{id} missing must statement"
    missing = for id <- ids -- names, do: "test/contracts missing obligation #{id}"

    duplicates =
      for {id, count} <- Enum.frequencies(names), count > 1, do: "duplicate obligation #{id}"

    empty =
      for file <- files,
          not Enum.any?(entries, &(elem(&1, 1) == file)),
          do: "#{file} missing obligation ID"

    owners =
      for file <- files,
          not Regex.match?(
            ~r/\A---\Rmodules:\R(?:\h+-\h+\S+\h*\R)+---(?:\R|\z)/,
            File.read!(file)
          ),
          do: "#{file} missing opening modules list"

    paths = if files == [], do: [], else: ["test/contracts"]
    {paths, ["obligation"], names, problems ++ missing ++ duplicates ++ empty ++ owners}
  end

  defp obligations(path) do
    for [id, body] <-
          Regex.scan(~r/^###\h+(\S+)(.*?)(?=^[#]{1,3}\h|\z)/ms, File.read!(path),
            capture: :all_but_first
          ) do
      {id, path, Regex.match?(~r/^- \*\*must:\*\*\h+\S/m, body)}
    end
  end

  defp missing_test({_, id}), do: missing_test(id)
  defp missing_test(id), do: "missing passing test #{id}"

  defp matches?(:api, {:file, path}, row),
    do: is_binary(row["api_module"]) and row["file"] == path

  defp matches?(:api, {:module, id}, row), do: row["api_module"] == id

  defp matches?(:examples, dir, row),
    do: String.starts_with?(row["file"], [dir <> "/", "test/" <> dir <> "/"])

  defp matches?(:performance, tag, row), do: row[tag] == true and row["load"] != row["bench"]
  defp matches?(:obligations, id, row), do: row["obligation"] == id
end
