defmodule Plumbline.Plugins.CovenantMutations do
  @moduledoc """
  Read saved Covenant mutation matrices for advisory feedback in climb.
  A matrix has no verified link to the current source or expected assertion.
  """

  alias Plumbline.Mutation.Reports

  @doc "Summarize saved reports without running a mutation campaign."
  @spec preview() :: String.t()
  def preview do
    case Path.wildcard("tmp/covenant/mutate/*/kill_matrix.json") do
      [] ->
        ""

      paths ->
        "\n\nCovenant mutations (saved, revision unverified)\n" <>
          Enum.map_join(paths, "\n", &read/1)
    end
  end

  defp read(path) do
    component = path |> Path.dirname() |> Path.basename()

    with {:ok, data} <- File.read(path),
         {:ok, %{"component" => ^component} = report} <- JSON.decode(data),
         {:ok, text} <- Reports.summary(report) do
      "  #{inspect(component)} · #{text}"
    else
      _ -> "  #{inspect(component)} · invalid matrix. Run mix plumbline.challenge."
    end
  end
end
