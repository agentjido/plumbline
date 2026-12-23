defmodule Plumbline.Execution do
  @moduledoc "The outcome of one command. Only a completed command supplies an exit code."
  alias Plumbline.Command

  @enforce_keys [:command]
  defstruct [:command, :exit_code, :error, output: ""]

  @type t :: %__MODULE__{
          command: Command.t(),
          exit_code: non_neg_integer() | nil,
          error: :launch_failed | :timeout | nil,
          output: String.t()
        }

  @doc "Record a completed command, including a nonzero exit."
  @spec completed(Command.t(), binary(), non_neg_integer()) :: t()
  def completed(command, output, code)
      when is_binary(output) and is_integer(code) and code >= 0 do
    text = output |> String.replace_invalid() |> String.trim_trailing()
    %__MODULE__{command: command, exit_code: code, output: text}
  end

  @doc "Record why a command could not supply a measurement."
  @spec failed(Command.t(), atom()) :: t()
  def failed(command, reason) when reason in [:timeout, :etimedout],
    do: %__MODULE__{command: command, error: :timeout, output: "Command timed out."}

  def failed(command, reason) when is_atom(reason),
    do: %__MODULE__{
      command: command,
      error: :launch_failed,
      output: "Could not start command (#{reason})."
    }

  @doc "Include the invocation in all reports and diagnostics for unsuccessful commands."
  @spec evidence(t()) :: map()
  def evidence(%__MODULE__{command: command} = run) do
    source = %{command: [command.executable | command.args]}
    if run.exit_code == 0, do: source, else: Map.put(source, :output, run.output)
  end
end
