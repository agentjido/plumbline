defmodule Plumbline.Plugins.TestSuite do
  @moduledoc """
  Require a minimum number of passing ExUnit tests in each selected file.
  Every test in the selection must run and pass. The check uses the project's
  exclusions unless the project explicitly includes a tag.

      [plugins: [{Plumbline.Plugins.TestSuite,
        minimum: %{"test/replay_test.exs" => 3}, include: ["replay"]}]]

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
        {:error, "Supply test file paths and positive integer minimums."}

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

  defp valid_file?({path, count}) do
    is_integer(count) and count > 0 and is_binary(path) and
      Regex.match?(~r/\Atest\/(?:[\w.-]+\/)*[\w.-]+_test\.exs\z/u, path) and
      Path.expand(path) == Path.join(File.cwd!(), path)
  end

  defp valid_tag?(tag), do: is_binary(tag) and Regex.match?(~r/\A[a-zA-Z_]\w*\z/, tag)

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(%{settings: %{minimum: minimum}}, %{output: output, exit_code: code}) do
    with {:ok, rows} <- TestEvidence.events(output, code) do
      verify(rows, minimum)
    end
  end

  defp verify(rows, minimum) do
    counts = rows |> Enum.filter(&(&1["status"] == "pass")) |> Enum.frequencies_by(& &1["file"])

    invalid =
      for row <- rows, row["status"] != "pass" or not Map.has_key?(minimum, row["file"]) do
        "#{row["file"]}:#{row["line"]} unexpected #{row["status"]} for #{row["name"]}"
      end

    missing =
      for {path, limit} <- Enum.sort(minimum),
          actual = Map.get(counts, path, 0),
          actual < limit do
        "#{path} expected at least #{limit} passing tests, got #{actual}"
      end

    case invalid ++ missing do
      [] -> {:ok, %Observation{metrics: %{tests: length(rows), files: map_size(counts)}}}
      problems -> {:error, Enum.join(problems, "\n")}
    end
  end
end
