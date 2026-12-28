defmodule Plumbline.Result do
  @moduledoc false
  alias Plumbline.{Check, Measurement}

  @doc "Return the prerequisites that have not been met in declaration order."
  @spec blocked_by(Check.t(), map()) :: [String.t()]
  def blocked_by(check, met), do: Enum.reject(check.requires, &is_map_key(met, &1))

  @doc "Assess one check from its reading or explain why it was skipped."
  @spec evaluate(Check.t(), {map(), keyword()}, map()) :: map()
  def evaluate(check, reading, met),
    do: row(check, outcome(check, reading, blocked_by(check, met)))

  @doc "Report a check that does not apply here, with the reason the project declared."
  @spec skip(Check.t(), map()) :: map()
  def skip(check, skip) do
    skipped = %{status: :skipped, reason: :skipped, action: :none, skip: skip, evidence: %{}}
    row(check, Map.merge(Measurement.evaluate(nil, check.rule), skipped))
  end

  @doc "Only saved model evaluations supply informational reviews."
  @spec review?(Check.t()) :: boolean()
  def review?(%Check{metadata: %{provider: {Plumbline.Plugins.LLM, _}}}), do: true
  def review?(%Check{}), do: false

  defp row(check, outcome) do
    result =
      Map.merge(outcome, %{
        id: check.id,
        fact: check.fact,
        rule: check.rule,
        severity: check.severity,
        unit: check.unit
      })

    if review?(check), do: Map.put(result, :review, true), else: result
  end

  defp outcome(check, {facts, opts}, []) do
    source = Map.get(opts[:evidence] || %{}, check.fact, %{})
    reason = unavailable(check.fact, source, opts[:errors] || %{}, opts[:at])
    value = if is_nil(reason), do: Map.get(facts, check.fact)
    result = Measurement.evaluate(value, check.rule)

    Map.merge(result, %{
      reason: reason || result.reason,
      action: action(result.status, check),
      evidence: source
    })
  end

  defp outcome(check, _, blocked) do
    Map.merge(Measurement.evaluate(nil, check.rule), %{
      reason: :unmet_prerequisite,
      action: :blocked,
      blocked_by: blocked,
      evidence: %{}
    })
  end

  defp action(:met, _), do: :none
  defp action(:unknown, _), do: :blocked
  defp action(:drift, %{repairable: true}), do: :plan
  defp action(:drift, _), do: :review

  defp unavailable(key, _, errors, _) when is_map_key(errors, key), do: :collection_error
  defp unavailable(_, %{status: status}, _, _) when status != :complete, do: :incomplete_evidence

  defp unavailable(_, %{expires_at: %DateTime{} = expiry}, _, %DateTime{} = at) do
    if DateTime.compare(at, expiry) != :lt, do: :stale_evidence
  end

  defp unavailable(_, %{expires_at: _}, _, _),
    do: raise(ArgumentError, "expected expires_at and at datetimes")

  defp unavailable(_, source, _, _) when is_non_struct_map(source), do: nil
  defp unavailable(_, _, _, _), do: raise(ArgumentError, "expected evidence map")
end
