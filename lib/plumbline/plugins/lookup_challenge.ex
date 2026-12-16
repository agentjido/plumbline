defmodule Plumbline.Plugins.LookupChallenge do
  @moduledoc """
  Bind the trusted experiment host's visible lookup result to this checkout.
  A JSON record is feedback for an agent. It never authorizes a CI pass.
  """

  alias Plumbline.Contract.Observation

  @script Path.expand("../../../experiments/llmdb_lookup.exs", __DIR__)
  @external_resource @script
  @script_digest Base.encode16(:crypto.hash(:sha256, File.read!(@script)))
  @declaration "test/contracts/llmdb/lookup.obligations.md"
  @fixture "test/support/llm_db/contract_fixture.ex"
  @proof "test/contracts/proofs/lookup_contract_test.exs"
  @witness ~w(obligation proof reason result expected_failure transformation)

  @doc "Reject stale snapshots, foreign scripts, calibration runs and missing witnesses."
  @spec measure(map() | nil, String.t(), String.t()) :: Observation.t()
  def measure(
        %{
          "snapshot" => snapshot,
          "defect" => id,
          "obligation" => "llmdb.lookup.I1",
          "proof" => @proof,
          "challenge_digest" => @script_digest,
          "calibration" => false,
          "result" => result
        } = record,
        snapshot,
        id
      ) do
    case_data = record |> Map.take(@witness) |> Map.merge(%{"id" => id, "status" => result})

    if result in ~w(detected survived) and valid?(record) do
      count = if result == "detected", do: 1, else: 0
      %Observation{metrics: %{detected: count}, cases: [case_data]}
    else
      %Observation{
        status: :partial,
        cases: [case_data],
        findings: ["Unverified lookup challenge"]
      }
    end
  end

  def measure(_, _, _) do
    %Observation{
      status: :unavailable,
      findings: ["Expected a current, non-calibration lookup challenge"]
    }
  end

  defp valid?(record) do
    File.regular?(@proof) and matches?(@declaration, record["obligation_revision"]) and
      matches?(@fixture, record["fixture_digest"])
  end

  defp matches?(file, digest) do
    case File.read(file) do
      {:ok, content} -> Base.encode16(:crypto.hash(:sha256, content)) == digest
      _ -> false
    end
  end
end
