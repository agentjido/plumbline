defmodule Plumbline.Executor do
  @moduledoc "Execute one isolated Mix command and bind its observations to its planned ID."

  alias Plumbline.Contract.{Execution, Observation, Spec}

  @type check :: %{id: String.t(), provider: module() | nil, spec: Spec.t()}

  @doc "Run the command once and clean up the result file even if execution fails."
  @spec run(check(), function(), IO.device()) :: Observation.result()
  def run(check, command, device \\ :stdio) do
    {result, _} = invoke(check, command, device)
    result
  end

  @doc "Keep the child log for terminal diagnostics without changing the decoder input."
  @spec capture(check(), function()) :: {Observation.result(), binary()}
  def capture(check, command), do: invoke(check, command, nil)

  defp invoke(%{id: id, spec: spec} = check, command, device) do
    path = if spec.result_file, do: result_path()

    try do
      {output, code} = execute(spec, command, path, device)
      input = if spec.output != :stream, do: output
      result = decode(check, %Execution{exit_code: code, output: input}, path)
      if device && spec.output == :json, do: display(device, result, output)
      {result, output}
    rescue
      error -> {failure(id, 1, Exception.message(error)), ""}
    after
      if path, do: File.rm(path)
    end
  end

  defp result_path do
    File.mkdir_p!("cover")
    Path.join("cover", ".plumbline-#{Base.encode16(:crypto.strong_rand_bytes(16))}.json")
  end

  defp execute(spec, command, path, device) do
    opts = [env: environment(spec, path), stderr_to_stdout: true]

    if spec.output == :stream and device do
      command.("mix", spec.args, Keyword.put(opts, :into, IO.stream(device, :line)))
    else
      {output, status} = command.("mix", Spec.execution_args(spec), opts)
      if device && spec.output != :json, do: IO.binwrite(device, output)
      {output, status}
    end
  end

  defp display(_, %{exit_code: 0}, _), do: :ok
  defp display(device, %{findings: []}, output), do: IO.binwrite(device, output)

  defp display(device, result, _) do
    for item <- result.findings, do: IO.puts(device, item["repair"] || item["message"])
  end

  defp environment(spec, path) do
    env =
      if List.keymember?(spec.env, "MIX_ENV", 0),
        do: spec.env,
        else: [{"MIX_ENV", to_string(Mix.env())} | spec.env]

    env = Enum.reject(env, fn {key, value} -> is_nil(value) and is_nil(System.get_env(key)) end)
    if path, do: env ++ [{elem(spec.result_file, 0), path}], else: env
  end

  defp read(_, nil), do: nil

  defp read(%{result_file: {_, mode}}, path) do
    case File.read(path) do
      {:ok, data} -> data
      {:error, :enoent} when mode == :optional -> nil
      {:error, error} -> raise "Cannot read check result file: #{:file.format_error(error)}"
    end
  end

  defp decode(%{id: id, provider: provider, spec: spec}, execution, path) do
    code = execution.exit_code
    execution = %{execution | result_file: read(spec, path)}

    if function_exported?(provider, :decode, 2) do
      case provider.decode(spec, execution) do
        {:ok, %Observation{} = observation} -> Observation.result(id, code, observation)
        {:error, reason} when is_binary(reason) and reason != "" -> failure(id, code, reason)
        _ -> failure(id, code, "Invalid decoder response.")
      end
    else
      Observation.result(id, code, %Observation{})
    end
  rescue
    error -> failure(id, execution.exit_code, Exception.message(error))
  catch
    kind, _ -> failure(id, execution.exit_code, "Decoder failed (#{kind}).")
  end

  defp failure(id, status, message) do
    message =
      if String.valid?(message) and message != "", do: message, else: "Invalid check result."

    IO.puts(:stderr, "Plumbline · #{id}: #{message}")
    Observation.result(id, max(status, 1), %Observation{findings: [message]})
  end
end
