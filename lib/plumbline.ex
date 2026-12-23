defmodule Plumbline do
  @moduledoc "Assess supplied facts against a standard."

  alias Plumbline.Assessment
  alias Plumbline.Measurement
  alias Plumbline.Standard

  @doc """
  Assess one set of facts without running tools or reading the clock.

  Supply string keys and scalar values or samples with an `:actual`, optional
  `:previous` and `:confidence`. Use `:errors` and `:evidence` maps keyed by
  fact. For expiring evidence or dated exceptions, pass a DateTime as `:at`.
  """
  @spec assess(Standard.t(), map(), keyword()) :: Assessment.t()
  def assess(standard, facts, opts \\ [])

  def assess(%Standard{id: id, checks: checks}, facts, opts)
      when is_binary(id) and is_non_struct_map(facts) do
    opts = Keyword.validate!(opts, at: nil, errors: %{}, evidence: %{}, exceptions: %{})
    errors = opts[:errors]
    evidence = opts[:evidence]
    exceptions = exceptions!(opts[:exceptions], checks, opts[:at])
    validate_sources!(checks, errors, evidence)

    rows =
      for check <- checks do
        source = Map.get(evidence, check.fact, %{})
        reason = unavailable(check.fact, source, errors, opts[:at])
        value = if is_nil(reason), do: Map.get(facts, check.fact)
        result = Measurement.evaluate(value, check.rule)

        Map.merge(result, %{
          id: check.id,
          fact: check.fact,
          evidence: source,
          reason: reason || result.reason,
          target: check.rule,
          required: check.required,
          severity: check.severity,
          unit: check.unit,
          intent: intent(check)
        })
      end

    statuses = Map.new(rows, &{&1.id, &1.status})

    results =
      Enum.zip_with(rows, checks, fn row, check ->
        row
        |> action(check, statuses)
        |> annotate(exceptions[row.id])
      end)

    %Assessment{standard: id, results: results, errors: errors}
  end

  def assess(_, _, _), do: raise(ArgumentError, "expected a check standard and a facts map")

  defp intent(%{required: true}), do: :constraint
  defp intent(%{rule: %{direction: _}}), do: :objective
  defp intent(_), do: :target

  defp validate_sources!(checks, errors, evidence)
       when is_non_struct_map(errors) and is_non_struct_map(evidence) do
    names = MapSet.new(checks, & &1.fact)

    unless Enum.all?(Map.keys(errors) ++ Map.keys(evidence), &MapSet.member?(names, &1)),
      do: raise(ArgumentError, "unknown fact key in errors or evidence")
  end

  defp validate_sources!(_, _, _), do: raise(ArgumentError, "expected fact-keyed maps")

  defp unavailable(key, _, errors, _) when is_map_key(errors, key), do: :collection_error
  defp unavailable(_, %{status: status}, _, _) when status != :complete, do: :incomplete_evidence

  defp unavailable(_, %{expires_at: %DateTime{} = expiry}, _, %DateTime{} = at) do
    if DateTime.compare(at, expiry) != :lt, do: :stale_evidence
  end

  defp unavailable(_, %{expires_at: _}, _, _),
    do: raise(ArgumentError, "expected expires_at and at datetimes")

  defp unavailable(_, source, _, _) when is_non_struct_map(source), do: nil
  defp unavailable(_, _, _, _), do: raise(ArgumentError, "expected evidence map")

  defp action(%{status: :met} = row, _, _), do: Map.put(row, :action, :none)
  defp action(%{status: :unknown} = row, _, _), do: Map.put(row, :action, :blocked)

  defp action(row, check, statuses) do
    case Enum.reject(check.requires, &(Map.fetch!(statuses, &1) == :met)) do
      [] -> Map.put(row, :action, if(check.repairable, do: :plan, else: :review))
      blocked -> Map.merge(row, %{action: :blocked, blocked_by: blocked})
    end
  end

  defp exceptions!(exceptions, _, _) when exceptions == %{}, do: %{}

  defp exceptions!(exceptions, checks, %DateTime{} = at) when is_non_struct_map(exceptions) do
    date =
      at
      |> DateTime.shift_zone!("Etc/UTC", Calendar.UTCOnlyTimeZoneDatabase)
      |> DateTime.to_date()

    required = for check <- checks, check.required, into: MapSet.new(), do: check.id

    Map.new(exceptions, fn
      {id, %{reason: reason, expires: %Date{} = expiry}} when is_binary(reason) ->
        unless MapSet.member?(required, id) and String.trim(reason) != "",
          do: raise(ArgumentError, "expected a requirement and an exception reason")

        {id,
         %{
           reason: reason,
           expires: Date.to_iso8601(expiry),
           expired: Date.compare(date, expiry) == :gt
         }}

      _ ->
        raise ArgumentError, "expected dated exceptions"
    end)
  end

  defp exceptions!(_, _, _),
    do: raise(ArgumentError, "expected exceptions and an explicit at datetime")

  defp annotate(row, nil), do: row

  defp annotate(row, item) do
    applied = row.status == :drift and not item.expired
    Map.put(row, :exception, Map.put(item, :applied, applied))
  end
end
