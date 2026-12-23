defmodule Plumbline.Plugins.Mix.Reach do
  @moduledoc "Check the architecture boundaries configured in .reach.exs."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Execution, Plugin, Recommendation, Runner}
  alias Plumbline.Plugins.Findings

  @impl true
  def check, do: Check.new!(:required, "reach", equals: 0)

  @impl true
  def command, do: Command.mix(~w(reach.check --arch))

  @impl true
  def recommend(%{evidence: %{output: output, command: _}} = row) do
    if String.contains?(output, "could not be found"),
      do: "Add Reach to the project and check the boundaries in .reach.exs.",
      else: Recommendation.at(row, "Remove the dependency that violates the configured boundary.")
  end

  def recommend(_), do: nil

  @impl true
  def observe(["reach"] = keys, opts) do
    if File.regular?(".reach.exs") do
      [{_, run}] = Runner.run([{"reach", command()}], opts[:env], opts[:command])
      result = if run.error, do: {:error, run.error}, else: {:ok, %{"reach" => run.exit_code}}
      {facts, fields} = Plugin.result(keys, result)
      {facts, Keyword.put(fields, :evidence, %{"reach" => Execution.evidence(run)})}
    else
      Findings.collect(keys, ".reach.exs", fn _ ->
        ["Define architecture boundaries in .reach.exs."]
      end)
    end
  end
end
