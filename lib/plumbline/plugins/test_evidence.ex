defmodule Plumbline.Plugins.TestEvidence do
  @moduledoc "Measure declarations and executed ExUnit cases independently."

  alias Plumbline.Behavior.Boundaries
  alias Plumbline.Contract.Observation
  alias Plumbline.Plugins.Obligations

  @env [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}]

  @doc "Collect evidence for a suite, its declared obligations, or their tagged proofs."
  @spec measure(
          :tests | :obligations | :obligation_tests,
          [String.t()] | Obligations.t(),
          function()
        ) ::
          Observation.t()
  def measure(step, required \\ [], command \\ &System.cmd/3)

  def measure(:tests, _, command), do: run([], command, &suite/1)

  def measure(step, ids, command) when is_list(ids),
    do: measure(step, Obligations.resolve(ids), command)

  def measure(:obligations, scope, _), do: Obligations.declarations(scope)

  def measure(:obligation_tests, scope, command) do
    evidence =
      if scope.paths == [],
        do: Obligations.proofs(scope, []),
        else: run(scope.paths, command, &Obligations.proofs(scope, &1))

    Boundaries.assess(evidence, scope)
  end

  @doc "Run the local behavior suite with additional tag exclusions. Never default to all tests."
  @spec scenarios(Obligations.t(), MapSet.t(String.t()), [String.t()], function()) ::
          Observation.t()
  def scenarios(%{tests: [], additional: []} = scope, ids, _, _),
    do: Obligations.proofs(scope, [], ids)

  def scenarios(scope, ids, exclusions, command),
    do:
      run(
        exclusions ++ scope.tests ++ scope.additional,
        command,
        &Obligations.proofs(scope, &1, ids)
      )

  defp run(paths, command, assess) do
    # --only would override the project's exclusions, including offline test settings.
    args = ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All"] ++ paths
    {output, code} = command.("mix", args, env: @env, stderr_to_stdout: true)

    case events(output, code) do
      {:ok, rows} -> assess.(rows)
      {:error, message} -> %Observation{status: :error, findings: [message]}
    end
  end

  @doc "Validate a complete ExUnit event stream before a check counts any test."
  @spec events(binary(), non_neg_integer()) :: {:ok, [map()]} | {:error, String.t()}
  def events(output, code) do
    records =
      output
      |> String.split("\n")
      |> Enum.filter(&String.starts_with?(&1, ~w(PLUMBLINE_TEST PLUMBLINE_SUITE)))

    rows = for "PLUMBLINE_TEST " <> json <- records, do: decode(json)

    cond do
      length(records) != length(rows) + 1 or
          List.last(records) != "PLUMBLINE_SUITE #{length(rows)}" ->
        {:error, "Incomplete ExUnit stream"}

      :invalid in rows ->
        {:error, "Invalid ExUnit record"}

      length(Enum.uniq_by(rows, & &1["id"])) != length(rows) ->
        {:error, "Duplicate ExUnit case ID"}

      code != 0 and not Enum.any?(rows, &(&1["status"] in ~w(fail unverified))) ->
        {:error, "mix test exited with code #{code}"}

      true ->
        {:ok, Enum.sort_by(rows, & &1["id"])}
    end
  end

  defp decode(json) do
    case JSON.decode(json) do
      {:ok,
       %{"id" => id, "status" => status, "name" => name, "file" => file, "line" => line} = row}
      when is_integer(line) and line >= 0 and status in ~w(pass fail skip excluded unverified) ->
        if Enum.all?([id, name, file], &(is_binary(&1) and String.trim(&1) != "")) do
          Map.take(
            row,
            ~w(id name file line status obligation invalid_obligation scenario invalid_scenario failure)
          )
        else
          :invalid
        end

      _ ->
        :invalid
    end
  end

  defp suite(rows) do
    findings = for row <- rows, row["status"] in ~w(fail unverified), do: finding(row)

    cond do
      Enum.any?(rows, &(&1["status"] == "unverified")) ->
        %Observation{status: :partial, cases: rows, findings: findings}

      Enum.any?(rows, &(&1["status"] in ~w(pass fail))) ->
        %Observation{metrics: %{failures: length(findings)}, cases: rows, findings: findings}

      true ->
        %Observation{status: :partial, cases: rows, findings: ["No executed tests"]}
    end
  end

  defp finding(row) do
    ids = row["obligation"] |> List.wrap() |> Enum.join(", ")

    %{
      id: row["id"],
      message: String.trim("#{ids} #{row["status"]} #{row["name"]}"),
      file: row["file"],
      line: row["line"]
    }
  end
end
