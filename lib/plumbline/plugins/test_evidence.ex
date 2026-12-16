defmodule Plumbline.Plugins.TestEvidence do
  @moduledoc "Measure declarations and executed ExUnit cases independently."

  alias Plumbline.Contract.Observation
  alias Plumbline.Plugins.Inventory

  @env [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}]

  @doc "Collect evidence for a suite, its declared obligations, or their tagged proofs."
  @spec measure(:tests | :obligations | :obligation_tests, [String.t()], function()) ::
          Observation.t()
  def measure(step, required \\ [], command \\ &System.cmd/3)

  def measure(:tests, _, command), do: run([], command, &suite/1)

  def measure(:obligations, required, _) do
    {paths, declared, issues} = Inventory.obligations(required)
    issues = if paths == [] and issues == [], do: ["No declared obligations"], else: issues

    cases =
      for id <- Enum.sort(Enum.uniq(declared ++ required)) do
        %{"id" => id, "status" => if(id in declared, do: "declared", else: "missing")}
      end

    %Observation{metrics: %{issues: length(issues)}, findings: Enum.sort(issues), cases: cases}
  end

  def measure(:obligation_tests, required, command) do
    {paths, declared, _} = Inventory.obligations(required)
    ids = Enum.uniq(if required == [], do: declared, else: required)

    cond do
      ids == [] -> %Observation{status: :partial, findings: ["No declared obligations"]}
      paths == [] -> proofs([], ids)
      true -> run(paths, command, &proofs(&1, ids))
    end
  end

  defp run(paths, command, assess) do
    # --only would override the project's exclusions, including offline test settings.
    args = ["test", "--seed", "0", "--formatter", "Plumbline.TestEvents.All"] ++ paths
    {output, code} = command.("mix", args, env: @env, stderr_to_stdout: true)

    records =
      output
      |> String.split("\n")
      |> Enum.filter(&String.starts_with?(&1, ~w(PLUMBLINE_TEST PLUMBLINE_SUITE)))

    rows = for "PLUMBLINE_TEST " <> json <- records, do: decode(json)

    cond do
      length(records) != length(rows) + 1 or
          List.last(records) != "PLUMBLINE_SUITE #{length(rows)}" ->
        %Observation{status: :error, findings: ["Incomplete ExUnit stream"]}

      :invalid in rows ->
        %Observation{status: :error, findings: ["Invalid ExUnit record"]}

      length(Enum.uniq_by(rows, & &1["id"])) != length(rows) ->
        %Observation{status: :error, findings: ["Duplicate ExUnit case ID"]}

      code != 0 and not Enum.any?(rows, &(&1["status"] in ~w(fail unverified))) ->
        %Observation{status: :error, findings: ["mix test exited with code #{code}"]}

      true ->
        assess.(Enum.sort_by(rows, & &1["id"]))
    end
  end

  defp decode(json) do
    case JSON.decode(json) do
      {:ok,
       %{"id" => id, "status" => status, "name" => name, "file" => file, "line" => line} = row}
      when is_binary(id) and is_binary(file) and is_integer(line) and is_binary(name) and
             status in ~w(pass fail skip excluded unverified) ->
        Map.take(row, ~w(id name file line status obligation))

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

  defp proofs(rows, ids) do
    groups = Enum.group_by(rows, & &1["obligation"])

    cases =
      Enum.flat_map(Enum.sort(ids), fn id ->
        Map.get(groups, id, [%{"id" => id, "obligation" => id, "status" => "missing"}])
      end)

    gaps = Enum.reject(cases, &(&1["status"] == "pass"))
    partial = Enum.any?(gaps, &(&1["status"] != "fail"))

    %Observation{
      metrics: %{missing: length(Enum.uniq_by(gaps, & &1["obligation"]))},
      status: if(partial, do: :partial, else: :complete),
      cases: cases,
      findings: Enum.map(gaps, &finding/1)
    }
  end

  defp finding(%{"status" => "missing", "obligation" => id}),
    do: %{id: id, message: "No proof for #{id}"}

  defp finding(row) do
    %{
      id: row["id"],
      message: String.trim("#{row["obligation"]} #{row["status"]} #{row["name"]}"),
      file: row["file"],
      line: row["line"]
    }
  end
end
