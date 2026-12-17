defmodule Plumbline.Terminal.Diagnostics do
  @moduledoc "Extract a short, readable failure from a check without changing its verdict."

  alias Plumbline.Contract.Observation

  @doc "Strip terminal controls from a child log before displaying any part of it."
  @spec clean(binary()) :: String.t()
  def clean(output) do
    output
    |> String.replace_invalid()
    |> String.replace(~r/\e\[[0-?]*[ -\/]*[@-~]|[\x00-\x08\x0b-\x1f\x7f]/, "")
  end

  @doc "Read locations from the default and one-line output of Credo."
  @spec credo(String.t()) :: [String.t()]
  def credo(output) do
    default = ~r/^┃ \[\w\] \S (.+)\n┃\s+(\S+:\d+(?::\d+)?)/mu
    single = ~r/^\[\w\] \S (\S+:\d+(?::\d+)?) (.+)$/mu

    for([_, message, path] <- Regex.scan(default, output), do: "#{path}  #{message}") ++
      for [_, path, message] <- Regex.scan(single, output), do: "#{path}  #{message}"
  end

  @doc "Prefer decoded findings, then show a bounded excerpt with a way to get the full log."
  @spec lines(Observation.result(), String.t()) :: [String.t()]
  def lines(%{exit_code: 0}, _), do: []

  def lines(row, output) do
    case Enum.split(messages(row, output), 8) do
      {[], []} ->
        ["#{row.id} exited with status #{row.exit_code}. Run mix plumbline --verbose."]

      {lines, []} ->
        lines

      {lines, _} ->
        lines ++ ["More details in mix plumbline --verbose."]
    end
  end

  defp messages(%{findings: [_ | _] = findings}, _), do: Enum.map(findings, &finding/1)

  defp messages(%{id: id}, output) when id in ~w(credo plumbline_credo) do
    case credo(output) do
      [] -> excerpt(output)
      lines -> lines
    end
  end

  defp messages(_, output), do: excerpt(output)

  defp finding(%{"message" => message} = item) do
    location = Enum.join(Enum.reject([item["file"], item["line"]], &is_nil/1), ":")
    clean(String.trim("#{location}  #{message}"))
  end

  defp excerpt(output) do
    lines = String.split(output, "\n", trim: true)

    case Enum.drop_while(
           lines,
           &(not Regex.match?(~r/^\s*(?:\d+\) test |\*\* |error: |warning: )/, &1))
         ) do
      [] -> Enum.take(lines, -9)
      errors -> errors
    end
  end
end
