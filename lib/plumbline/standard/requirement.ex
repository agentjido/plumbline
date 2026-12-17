defmodule Plumbline.Standard.Requirement do
  @moduledoc """
  One observable guarantee at a public boundary. Use a single tagged test
  or map each named scenario to the result an independent test must observe.
  """

  @enforce_keys [:id, :boundary, :must]
  defstruct @enforce_keys ++ [:cases]

  @type t :: %__MODULE__{
          id: String.t(),
          boundary: String.t(),
          must: String.t(),
          cases: nil | %{required(String.t()) => String.t()}
        }
end
