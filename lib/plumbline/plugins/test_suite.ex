defmodule Plumbline.Plugins.TestSuite do
  @moduledoc """
  Require a minimum number of passing ExUnit tests in each selected file.
  Every test in the selection must run and pass. The check uses the project's
  exclusions unless the project explicitly includes a tag.

      [plugins: [{Plumbline.Plugins.TestSuite,
        minimum: %{"test/replay_test.exs" => 3}, include: ["replay"]}]]

  To require specific scenarios in one file, use a map of string
  `@tag scenario: "name"` values to positive minimums in place of the
  file count. Every selected test in that file needs a scenario tag.

  Use literal file paths under test/. Supply nonsecret environment overrides
  as a list of string pairs. A nil value clears a variable in the child.
  """

  @behaviour Plumbline.Plugin
  alias Plumbline.Contract.{Context, Execution, Observation, Spec}
  alias Plumbline.Plugins.TestEvidence

  @command ~w(test --seed 0 --formatter Plumbline.TestEvents.All)
  @env [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}]

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()} | {:error, String.t()}
  def plan(_context, opts) do
    options = Keyword.validate!(opts, minimum: %{}, include: [], env: [])
    minimum = options[:minimum]
    tags = options[:include]

    cond do
      not (is_map(minimum) and map_size(minimum) > 0 and Enum.all?(minimum, &valid_file?/1)) ->
        {:error, "Supply test file paths and positive minimums per file or named scenario."}

      not (is_list(tags) and Enum.all?(tags, &valid_tag?/1)) ->
        {:error, "Supply include as a list of tag names."}

      true ->
        include = Enum.flat_map(tags, &["--include", &1])
        files = Enum.sort(Map.keys(minimum))

        {:ok,
         %Spec{
           args: @command ++ include ++ files,
           env: @env ++ options[:env],
           output: :capture,
           settings: %{minimum: minimum},
           description: "Require passing tests in each selected ExUnit file."
         }}
    end
  end

  defp valid_file?({path, target}) do
    valid_target?(target) and is_binary(path) and
      Regex.match?(~r/\Atest\/(?:[\w.-]+\/)*[\w.-]+_test\.exs\z/u, path) and
      Path.expand(path) == Path.join(File.cwd!(), path)
  end

  defp valid_target?(scenarios) when is_map(scenarios) do
    map_size(scenarios) > 0 and
      Enum.all?(scenarios, fn {id, n} -> valid_id?(id) and positive?(n) end)
  end

  defp valid_target?(n), do: positive?(n)
  defp positive?(n), do: is_integer(n) and n > 0
  defp valid_id?(id), do: is_binary(id) and id != "" and String.trim(id) == id

  defp valid_tag?(tag), do: is_binary(tag) and Regex.match?(~r/\A[a-zA-Z_]\w*\z/, tag)

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(%{settings: %{minimum: minimum}}, %{output: output, exit_code: code}) do
    with {:ok, rows} <- TestEvidence.events(output, code) do
      verify(rows, minimum)
    end
  end

  defp verify(rows, minimum) do
    errors =
      for row <- rows, issue = problem(row, minimum[row["file"]]) do
        "#{row["file"]}:#{row["line"]} #{issue} for #{row["name"]}"
      end

    passed = Enum.filter(rows, &(&1["status"] == "pass"))
    files = Enum.group_by(passed, & &1["file"])

    missing =
      Enum.flat_map(Enum.sort(minimum), fn {path, target} ->
        gaps(path, target, Map.get(files, path, []))
      end)

    case errors ++ missing do
      [] -> {:ok, %Observation{metrics: metrics(rows, files, minimum)}}
      problems -> {:error, Enum.join(problems, "\n")}
    end
  end

  defp metrics(rows, files, minimum) do
    scenarios = for {_, target} <- minimum, is_map(target), do: map_size(target)
    %{tests: length(rows), files: map_size(files), scenarios: Enum.sum(scenarios)}
  end

  defp problem(_row, nil), do: "unexpected file"
  defp problem(%{"status" => status}, _) when status != "pass", do: "unexpected #{status}"

  defp problem(row, target) when is_map(target) do
    unless valid_id?(row["scenario"]), do: "missing scenario"
  end

  defp problem(_, _), do: nil

  defp gaps(path, target, rows) when is_map(target) do
    counts = Enum.frequencies_by(rows, & &1["scenario"])

    for {id, limit} <- Enum.sort(target),
        actual = Map.get(counts, id, 0),
        actual < limit,
        do: message("#{path} scenario #{id}", limit, actual)
  end

  defp gaps(path, limit, rows) do
    if length(rows) < limit, do: [message(path, limit, length(rows))], else: []
  end

  defp message(label, limit, actual),
    do: "#{label} expected at least #{limit} passing tests, got #{actual}"
end
