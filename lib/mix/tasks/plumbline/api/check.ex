defmodule Mix.Tasks.Plumbline.Api.Check do
  @moduledoc false
  use Mix.Task

  alias Plumbline.Plugins.Practice

  @impl true
  @spec run([String.t()]) :: :ok
  def run(paths), do: run(paths, &System.cmd/3)

  @doc false
  @spec run([String.t()], function()) :: :ok
  def run([_ | _] = paths, command) do
    unless Mix.env() == :test, do: Mix.raise("Run API checks through mix plumbline.ci.")

    case Practice.run_api(paths, [], command) do
      %{status: :pass, tests: count} ->
        Mix.shell().info("API contracts passed: #{count}")

      %{findings: findings} ->
        Mix.raise(Enum.join(["Run every public_api test." | findings], "\n"))
    end
  end

  def run(_, _), do: Mix.raise("Run API checks through mix plumbline.ci.")
end
