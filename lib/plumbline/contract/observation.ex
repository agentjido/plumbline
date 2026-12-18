defmodule Plumbline.Contract.Observation do
  @moduledoc """
  Measurements and diagnostics for one check. A finding can be a message or
  a map with a message and optional file, line, rule and repair. Metric names
  and finding keys are stored as strings so fresh and saved results agree.
  """

  defstruct metrics: %{}, findings: [], cases: [], status: :complete

  @type status :: :complete | :partial | :error | :unavailable
  @type finding :: %{
          required(:message) => String.t(),
          optional(:id) => String.t(),
          optional(:symbol) => String.t(),
          optional(:file) => String.t(),
          optional(:line) => pos_integer(),
          optional(:rule) => String.t(),
          optional(:repair) => String.t()
        }
  @type t :: %__MODULE__{
          metrics: %{optional(atom() | String.t()) => number()},
          findings: [String.t() | finding()],
          cases: [%{required(String.t()) => term()}],
          status: status()
        }

  @type result :: %{
          optional(:cases) => [map()],
          id: String.t(),
          exit_code: non_neg_integer(),
          metrics: %{optional(String.t()) => number()},
          findings: [map()]
        }

  @doc "Normalize decoder output to the same shape as a saved observation."
  @spec result(String.t(), non_neg_integer(), t()) :: result()
  def result(id, code, %__MODULE__{metrics: metrics, findings: findings, cases: cases}) do
    row = %{
      id: id,
      exit_code: code,
      metrics: string_keys(metrics),
      findings: Enum.map(findings, &finding/1)
    }

    row = if id == "obligations" and cases != [], do: Map.put(row, :cases, cases), else: row
    if valid?(row), do: row, else: raise(ArgumentError, "invalid observation")
  end

  @doc "Keep execution completeness and case identities alongside normalized measurements."
  @spec evidence(t()) :: map()
  def evidence(%__MODULE__{} = observation) do
    %{
      "status" => to_string(observation.status),
      "metrics" => string_keys(observation.metrics),
      "findings" => Enum.map(observation.findings, &finding/1),
      "cases" => Enum.sort_by(observation.cases, & &1["id"])
    }
  end

  defp string_keys(map) when is_map(map) do
    fields =
      Map.new(map, fn {key, value} when is_atom(key) or is_binary(key) ->
        {to_string(key), value}
      end)

    if map_size(fields) != map_size(map), do: raise(ArgumentError, "duplicate observation keys")
    fields
  end

  defp finding(message) when is_binary(message), do: %{"message" => message}
  defp finding(fields), do: string_keys(fields)

  @doc "Validate an observation before it can support an assessment."
  @spec valid?(term()) :: boolean()
  def valid?(%{id: id, exit_code: code, metrics: metrics, findings: findings}) do
    text?(id) and is_integer(code) and code >= 0 and
      is_map(metrics) and Enum.all?(metrics, fn {k, v} -> text?(k) and is_number(v) end) and
      is_list(findings) and Enum.all?(findings, &valid_finding?/1)
  end

  def valid?(_), do: false

  defp valid_finding?(%{"message" => _} = finding) do
    Enum.all?(finding, fn
      {"line", line} -> is_integer(line) and line > 0
      {key, value} when key in ~w(id message rule file repair symbol) -> text?(value)
      _ -> false
    end)
  end

  defp valid_finding?(_), do: false

  defp text?(s), do: is_binary(s) and s != "" and String.valid?(s)
end
