defmodule Mix.Tasks.Plumbline.Step do
  use Mix.Task
  alias Plumbline.CoverageReport
  alias Plumbline.Plan
  alias Plumbline.Practices

  @shortdoc "Run one independent Plumbline step"
  @moduledoc "Use mix plumbline --only STEP [--agent] for the configured requirements."

  @impl true
  @spec run([String.t()]) :: :ok
  def run([name, json]), do: execute(Practices.resolve(name), JSON.decode!(json), false)
  def run([name]), do: selected(name, false)
  def run(_), do: Mix.raise("Usage: mix plumbline.step STEP")

  @doc "Run the selected step with its configured requirements."
  @spec selected(String.t(), boolean()) :: :ok
  def selected("coverage", agent), do: CoverageReport.run(agent)

  def selected(name, agent) do
    key = Practices.resolve(name)

    ids =
      case List.keyfind(Plan.current(), key, 0) do
        {_, _, {["plumbline.step", ^name, json], _}} -> JSON.decode!(json)
        _ -> []
      end

    execute(key, ids, agent)
  end

  defp execute(key, ids, agent) do
    result = Practices.run(key, ids)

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
end
