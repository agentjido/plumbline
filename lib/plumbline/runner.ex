defmodule Plumbline.Runner do
  @moduledoc "Execute commands sequentially in the caller and retain each outcome."
  alias Plumbline.{Command, Execution}

  @launch_errors ~w(enoent eacces eagain enametoolong emfile enfile enoexec eperm timeout etimedout)a

  @type executor :: (String.t(), [String.t()], keyword() ->
                       {binary(), non_neg_integer()} | {:error, atom()})

  @doc "Run in declaration order. A launch error or timeout does not skip the next command."
  @spec run([{String.t(), Command.t()}], atom() | nil, executor()) :: [
          {String.t(), Execution.t()}
        ]
  def run(commands, env, execute \\ &System.cmd/3) do
    for {key, command} <- commands, do: {key, invoke(command, command.env || env, execute)}
  end

  defp invoke(command, env, execute) do
    overrides = if env, do: [{"MIX_ENV", to_string(env)}], else: []

    case execute.(command.executable, command.args, env: overrides, stderr_to_stdout: true) do
      {:error, reason} -> Execution.failed(command, reason)
      {output, code} -> Execution.completed(command, output, code)
    end
  catch
    :error, reason when reason in @launch_errors -> Execution.failed(command, reason)
    :exit, :timeout -> Execution.failed(command, :timeout)
    :exit, {:timeout, _} -> Execution.failed(command, :timeout)
  end
end
