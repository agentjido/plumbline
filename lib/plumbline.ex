defmodule Plumbline do
  @moduledoc "Assess supplied facts against a standard."

  alias Plumbline.Assessment
  alias Plumbline.Result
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

    {results, _} =
      Enum.map_reduce(checks, %{}, fn check, met ->
        row = Result.evaluate(check, {facts, opts}, met)
        met = if row.status == :met, do: Map.put(met, check.id, true), else: met
        {Assessment.annotate(row, exceptions[check.id]), met}
      end)

    %Assessment{standard: id, results: results, errors: errors}
  end

  def assess(_, _, _), do: raise(ArgumentError, "expected a check standard and a facts map")

  defp validate_sources!(checks, errors, evidence)
       when is_non_struct_map(errors) and is_non_struct_map(evidence) do
    names = MapSet.new(checks, & &1.fact)

    unless Enum.all?(Map.keys(errors) ++ Map.keys(evidence), &MapSet.member?(names, &1)),
      do: raise(ArgumentError, "unknown fact key in errors or evidence")
  end

  defp validate_sources!(_, _, _), do: raise(ArgumentError, "expected fact-keyed maps")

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
end
