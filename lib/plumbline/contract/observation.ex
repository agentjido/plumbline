# Preserve the module name used by existing callers.
# credo:disable-for-next-line CredoNaming.Check.Consistency.ModuleFilename
defmodule Plumbline.Plugin.Observation do
  @moduledoc """
  Measurements and diagnostics for one check. A finding can be a message or
  a map with a message and optional file, line, rule and repair. Metric names
  and finding keys are stored as strings so fresh and saved results agree.
  """

  defstruct metrics: %{}, findings: []

  @type finding :: %{
          required(:message) => String.t(),
          optional(:file) => String.t(),
          optional(:line) => pos_integer(),
          optional(:rule) => String.t(),
          optional(:repair) => String.t()
        }
  @type t :: %__MODULE__{
          metrics: %{optional(atom() | String.t()) => number()},
          findings: [String.t() | finding()]
        }

  @type result :: %{
          id: String.t(),
          exit_code: non_neg_integer(),
          metrics: %{optional(String.t()) => number()},
          findings: [map()]
        }

  @doc "Normalize decoder output to the same shape as a saved observation."
  @spec result(String.t(), non_neg_integer(), t()) :: result()
  def result(id, code, %__MODULE__{metrics: metrics, findings: findings}) do
    row = %{
      id: id,
      exit_code: code,
      metrics: string_keys(metrics),
      findings: Enum.map(findings, &finding/1)
    }

    if valid?(row), do: row, else: raise(ArgumentError, "invalid observation")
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
      {key, value} when key in ~w(message rule file repair) -> text?(value)
      _ -> false
    end)
  end

  defp valid_finding?(_), do: false

  defp text?(s), do: is_binary(s) and s != "" and String.valid?(s)
end
