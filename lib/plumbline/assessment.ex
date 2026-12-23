defmodule Plumbline.Assessment do
  @moduledoc """
  Results in declaration order. Review all drift with `climb/2`,
  including drift that a temporary exception permits in CI.
  """

  @enforce_keys [:standard, :results, :errors]
  defstruct @enforce_keys
  @type t :: %__MODULE__{standard: String.t(), results: [map()], errors: map()}

  @doc "Whether all requirements are met or have an active exception for known drift."
  @spec passed?(t()) :: boolean()
  def passed?(%__MODULE__{results: rows}) do
    Enum.all?(rows, fn
      %{required: false} -> true
      %{exception: %{applied: true}} -> true
      row -> row.status == :met
    end)
  end

  @doc "Whether every check is met, including targets and excepted checks."
  @spec met?(t()) :: boolean()
  def met?(%__MODULE__{results: rows}), do: Enum.all?(rows, &(&1.status == :met))

  @doc "Rank unresolved checks by intent, severity and ID. Set a positive limit for a shorter list."
  @spec climb(t(), keyword()) :: [map()]
  def climb(%__MODULE__{results: rows}, opts \\ []) do
    limit = Keyword.validate!(opts, [:limit])[:limit]
    targets = %{constraint: 0, target: 1, objective: 2}
    severity = %{critical: 0, warning: 1, info: 2}

    gaps =
      rows
      |> Enum.reject(&(&1.status == :met))
      |> Enum.sort_by(&{targets[&1.intent], severity[&1.severity], &1.id})

    case limit do
      nil -> gaps
      n when is_integer(n) and n > 0 -> Enum.take(gaps, n)
      _ -> raise ArgumentError, "expected a positive limit"
    end
  end
end
