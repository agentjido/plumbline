defmodule Plumbline.Plugins.Mix.ExDNA do
  @moduledoc "Check for duplicate code with the project's ExDNA dependency."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Recommendation}

  @impl true
  def check, do: Check.new!(:required, "ex_dna", equals: 0)

  @impl true
  def command, do: Command.mix(~w(ex_dna --max-clones 0))

  @impl true
  def recommend(%{status: :drift, evidence: %{output: output}} = row) do
    if String.contains?(output, "could not be found"),
      do: "Add ExDNA to the project and run mix ex_dna --max-clones 0.",
      else: Recommendation.at(row, "Review the duplicate blocks for shared logic.")
  end

  def recommend(_), do: nil
end
