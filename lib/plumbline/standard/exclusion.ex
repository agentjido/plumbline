defmodule Plumbline.Standard.Exclusion do
  @moduledoc """
  A capability outside the approved product scope. State why it is excluded.

  An exclusion always needs maintainer judgment. The optional
  `check: {:direct_dependency, :app}` only checks for the named direct
  dependency. It cannot prove the absence of the capability.
  """

  @enforce_keys [:id, :capability, :reason]
  defstruct @enforce_keys ++ [:check]

  @type t :: %__MODULE__{
          id: String.t(),
          capability: String.t(),
          reason: String.t(),
          check: nil | {:direct_dependency, atom()}
        }
end
