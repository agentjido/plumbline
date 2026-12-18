defmodule Plumbline.Standard.Requirement do
  @moduledoc """
  One observable guarantee at a public boundary.

  Set exactly one of `must` and `must_not`. A positive guarantee can use a
  single tagged test. For a negative guarantee, give a `reason` and map each
  named case to the result its test must observe. Use a verb after `must_not`,
  for example `must_not: "write the approved lock"`.
  """

  @enforce_keys [:id, :boundary]
  defstruct @enforce_keys ++ [:must, :must_not, :reason, :cases]

  @type t :: %__MODULE__{
          id: String.t(),
          boundary: String.t(),
          must: String.t() | nil,
          must_not: String.t() | nil,
          reason: String.t() | nil,
          cases: nil | %{required(String.t()) => String.t()}
        }

  @doc "Return the complete rule for a validated declaration."
  @spec statement(t()) :: String.t()
  def statement(%__MODULE__{must_not: nil, must: text}), do: text
  def statement(%__MODULE__{must_not: text}), do: "Must not " <> text
end
