defmodule Plumbline.Plugins.LLM.Codex do
  @moduledoc false
  alias Plumbline.Plugins.LLM.{Sandbox, Specs, Trials, Workspace}

  @instruction """
  Return complete replacement files for changed lib/**/*.ex only via the output schema.
  Format as mix format expects. If the rule is unclear or conflicts with the reviewed test,
  return an empty files array to stop for review.
  """
  @schema %{
    type: "object",
    additionalProperties: false,
    required: ["files"],
    properties: %{
      files: %{
        type: "array",
        items: %{
          type: "object",
          additionalProperties: false,
          required: ["path", "content"],
          properties: %{path: %{type: "string"}, content: %{type: "string"}}
        }
      }
    }
  }
  @arguments ~w(exec --ephemeral --ignore-user-config --skip-git-repo-check --sandbox read-only --disable shell_tool --disable shell_snapshot --json --output-schema)
  @usage ~w(input_tokens cached_input_tokens output_tokens reasoning_output_tokens cache_write_input_tokens)
  @budget 262_144

  @spec executable!() :: Path.t()
  def executable! do
    Sandbox.available!()
    exe = System.get_env("CODEX_BIN", "")

    unless Path.type(exe) == :absolute and File.regular?(exe) and System.find_executable(exe),
      do:
        raise(ArgumentError, "Set CODEX_BIN to the absolute path of the native Codex executable")

    exe
  end

  @spec prepare(map(), Path.t(), map(), [Path.t()]) :: map()
  def prepare(request, dir, files, contracts) do
    paths =
      if writer = request[:writer] do
        Enum.sort(Enum.uniq(writer ++ Enum.filter(contracts, &Map.has_key?(files, &1))))
      else
        files |> Map.keys() |> Enum.filter(&include?(&1, contracts)) |> Enum.sort()
      end

    context =
      Enum.map(paths, fn path ->
        content = File.read!(Path.join(dir, path))

        unless String.valid?(content) and Specs.sha(content) == files[path],
          do: raise(ArgumentError, "Invalid or changed Codex input #{path}")

        ["\n--- ", path, " ---\n", content]
      end)

    input = IO.iodata_to_binary([@instruction, request.prompt, context])

    if byte_size(input) > @budget,
      do: raise(ArgumentError, "Codex input exceeds #{@budget} bytes")

    Map.merge(request, %{
      provider: "codex",
      input_bytes: byte_size(input),
      prompt: input,
      prompt_sha256: Specs.sha(input),
      budget_bytes: @budget,
      context: Map.take(files, paths),
      snapshot_sha256: Specs.sha(context)
    })
  end

  defp include?("lib/" <> path, _), do: String.ends_with?(path, ".ex")
  defp include?("test/support/" <> path, _), do: String.ends_with?(path, ".ex")

  defp include?(path, contracts), do: path in contracts

  @spec run(Path.t(), Path.t(), binary()) :: {:ok, map()} | {:error, term()}
  def run(exe, dir, input) do
    Trials.temporary(fn tmp ->
      tmp = File.cd!(tmp, &File.cwd!/0)
      schema = Path.join(tmp, "schema.json")
      File.write!(schema, JSON.encode!(@schema), [:exclusive])
      spec = Sandbox.writer(tmp, Path.dirname(dir), exe, Enum.concat(@arguments, [schema, "-"]))
      {output, status} = Trials.run(spec, input, :climb)
      apply_result(dir, output, status)
    end)
  end

  @spec apply_result(Path.t(), binary(), integer()) :: {:ok, map()} | {:error, term()}
  def apply_result(dir, output, 0) when byte_size(output) <= 1_048_576 do
    lines = String.split(output, "\n", trim: true)

    with [%{"type" => "thread.started"}, %{"type" => "turn.started"} | rest] <-
           Enum.map(lines, &JSON.decode!/1),
         [%{"type" => "turn.completed", "usage" => usage}, message | previous] <-
           Enum.reverse(rest),
         true <- Enum.all?(previous, &intermediate?/1),
         %{"type" => "item.completed", "item" => %{"type" => "agent_message", "text" => text}}
         when is_binary(text) <- message,
         {:ok, %{"files" => files} = reply} when map_size(reply) == 1 and is_list(files) <-
           JSON.decode(text),
         true <- valid_usage?(usage),
         :ok <- write_files(dir, files) do
      {:ok, %{exit: 0, output_sha256: Specs.sha(output), usage: Map.take(usage, @usage)}}
    else
      {:error, :protected_edit} -> {:error, :protected_edit}
      {:error, :no_proposal} -> {:error, :no_proposal}
      _ -> {:error, :invalid_output}
    end
  rescue
    JSON.DecodeError -> {:error, :invalid_output}
    File.Error -> {:error, :invalid_edit}
  end

  def apply_result(_, _, 0), do: {:error, :invalid_output}
  def apply_result(_, _, code), do: {:error, "Codex exited with status #{code}"}

  defp intermediate?(%{"type" => "item.completed", "item" => %{"type" => type}}),
    do: type in ["reasoning", "agent_message"]

  defp intermediate?(_), do: false

  defp valid_usage?(%{"input_tokens" => _, "output_tokens" => _} = usage),
    do: Enum.all?(Map.take(usage, @usage), fn {_, n} -> is_integer(n) and n >= 0 end)

  defp valid_usage?(_), do: false

  defp write_files(_, []), do: {:error, :no_proposal}

  defp write_files(dir, files) do
    paths =
      for %{"path" => path, "content" => content} = file <- files,
          map_size(file) == 2 and is_binary(path) and is_binary(content),
          Workspace.editable?(path) and String.trim(content) != "",
          do: String.downcase(path)

    if length(files) <= 64 and length(Enum.uniq(paths)) == length(files) do
      Workspace.manifest(dir)

      Enum.each(files, fn %{"path" => path, "content" => content} ->
        dest = Path.join(dir, path)
        File.mkdir_p!(Path.dirname(dest))
        File.write!(dest, String.trim_trailing(content) <> "\n")
      end)
    else
      {:error, :protected_edit}
    end
  end
end
