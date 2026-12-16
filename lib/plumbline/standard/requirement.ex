defmodule Plumbline.Standard.Requirement do
  @moduledoc """
  One observable guarantee at a public boundary. Each case maps a stable
  scenario name to the result an independent test must observe.
  """

  @enforce_keys [:id, :boundary, :must, :cases]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          boundary: String.t(),
          must: String.t(),
          cases: %{required(String.t()) => String.t()}
        }
end
