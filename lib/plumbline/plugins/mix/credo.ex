defmodule Plumbline.Plugins.Mix.Credo do
  @moduledoc "Count strict Credo findings with the project configuration."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Execution, Runner}

  @impl true
  def check, do: Check.new!(:required, "credo", equals: 0)

  @impl true
  def command, do: Command.mix(~w(credo --strict --format json))

  @impl true
  def observe([key], opts), do: read(key, command(), opts)

  @doc false
  def read(key, cmd, opts) do
    [{_, run}] = Runner.run([{key, cmd}], opts[:env], opts[:command])
    evidence = Map.put(Execution.evidence(run), :exit_code, run.exit_code)

    with {:ok, %{"issues" => issues}} when is_list(issues) <- JSON.decode(run.output),
         true <- Enum.all?(issues, &valid?/1),
         true <- issues != [] or run.exit_code == 0 do
      rules = Enum.frequencies_by(issues, & &1["check"])
      info = Map.merge(evidence, %{findings: issues, rules: rules})

      info =
        if issues == [],
          do: info,
          else: Map.put(info, :output, Enum.map_join(issues, "\n", &summary/1))

      {%{key => length(issues)}, evidence: %{key => info}}
    else
      _ ->
        {%{},
         errors: %{key => run.error || "Check the Credo JSON report and configuration."},
         evidence: %{key => evidence}}
    end
  end

  defp valid?(%{"check" => rule, "filename" => path, "message" => message}),
    do: is_binary(rule) and is_binary(path) and is_binary(message)

  defp valid?(_), do: false

  defp summary(issue) do
    location =
      [issue["filename"], issue["line_no"], issue["column"]]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(":")

    "#{location} #{issue["check"]} · #{issue["message"]}"
  end

  @impl true
  def recommend(%{evidence: %{findings: [first | _]}}), do: summary(first)
  def recommend(_), do: nil
end
