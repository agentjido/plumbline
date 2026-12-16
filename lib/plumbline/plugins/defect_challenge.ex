defmodule Plumbline.Plugins.DefectChallenge do
  @moduledoc """
  Check a trusted runner's report against the project's declaration and a
  fresh proof execution. A report provides agent feedback only.
  """

  alias Plumbline.Contract.Observation
  alias Plumbline.Plugins.{Inventory, Obligations}

  @paths ~w(script fixture declaration proof)
  @labels ~w(defect obligation test_id expected_failure)
  @identity @labels ++ ~w(proof scenario transformation)
  @witness @identity ++ ~w(reason result baseline applications defect_confirmed variant)

  @doc "Read the expected test, source edit and assertion from the project."
  @spec reference() :: map()
  def reference do
    with {:ok, data} <- File.read("test/fixtures/defect.json"),
         {:ok, %{"transformation" => edit} = ref} <- JSON.decode(data),
         %{"file" => file, "from" => from, "to" => to} when is_binary(to) and from != to <- edit,
         true <- local?(file) and Enum.all?(@paths, &local?(ref[&1])),
         true <- present?(from) and Enum.all?(@labels, &present?(ref[&1])) do
      Map.take(ref, @identity ++ @paths)
    else
      _ -> %{}
    end
  end

  defp local?(path),
    do: present?(path) and Path.type(path) == :relative and ".." not in Path.split(path)

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  @doc "Count only the expected assertion failure after a single confirmed edit."
  @spec measure(map() | nil, String.t(), map(), Obligations.t(), Observation.t()) ::
          Observation.t()
  def measure(
        %{
          "snapshot" => snapshot,
          "calibration" => false,
          "baseline" => "pass",
          "applications" => 1,
          "defect_confirmed" => true
        } = record,
        snapshot,
        %{"defect" => id} = ref,
        %{issues: []} = scope,
        %Observation{status: :complete, findings: [], cases: cases}
      ) do
    cond do
      Map.take(record, @identity) != Map.take(ref, @identity) or not current?(ref, record) ->
        unverified("Challenge inputs differ from the project reference")

      not declared?(ref, scope) or not Enum.any?(cases, &bound?(&1, ref)) ->
        unverified("No matching declared obligation and passing proof")

      not applicable?(ref["transformation"]) ->
        unverified("The source edit must apply exactly once")

      true ->
        assess(id, record)
    end
  end

  def measure(_, _, _, _, _),
    do: unverified("Expected a current challenge, clean proof and confirmed defect")

  defp current?(ref, record) do
    File.regular?(ref["proof"]) and
      matches?(ref["script"], record["challenge_digest"]) and
      matches?(ref["declaration"], record["obligation_revision"]) and
      matches?(ref["fixture"], record["fixture_digest"])
  end

  defp matches?(file, digest) do
    File.regular?(file) and Base.encode16(:crypto.hash(:sha256, File.read!(file))) == digest
  end

  defp declared?(%{"declaration" => "test/plumbline/standard.exs"} = ref, scope) do
    ref["proof"] in scope.tests and
      Enum.any?(
        scope.requirements,
        &(&1.id == ref["obligation"] and Map.has_key?(&1.cases, ref["scenario"]))
      )
  end

  defp declared?(ref, scope) do
    path = ref["declaration"]
    {ids, issues} = Inventory.obligations_in({path, File.read!(path)})

    issues == [] and path in Path.wildcard("test/contracts/**/*.obligations.md") and
      ref["obligation"] in ids and ref["obligation"] in scope.covenants
  end

  defp bound?(row, ref) do
    row["status"] == "pass" and row["file"] == ref["proof"] and
      row["obligation"] == ref["obligation"] and row["scenario"] == ref["scenario"] and
      (row["test_id"] || row["id"]) == ref["test_id"]
  end

  defp applicable?(%{"file" => file, "from" => from}) do
    File.regular?(file) and match?([_, _], String.split(File.read!(file), from, parts: 3))
  end

  defp assess(id, record) do
    failure = %{
      "status" => "fail",
      "failure" => "assertion",
      "assertion" => record["expected_failure"]
    }

    pass = %{"status" => "pass"}

    case {record["result"], record["variant"], present?(record["reason"])} do
      {"detected", ^failure, true} -> measured(id, record, 1)
      {"survived", ^pass, true} -> measured(id, record, 0)
      _ -> unverified("Expected a matching assertion failure or a passing variant")
    end
  end

  defp measured(id, record, count) do
    witness =
      record |> Map.take(@witness) |> Map.merge(%{"id" => id, "status" => record["result"]})

    %Observation{metrics: %{detected: count}, cases: [witness]}
  end

  defp unverified(reason), do: %Observation{status: :unavailable, findings: [reason]}
end
