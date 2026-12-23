defmodule Plumbline.Command do
  @moduledoc "An executable and its arguments, with an optional Mix environment."

  @enforce_keys [:executable, :args]
  defstruct [:executable, :args, :env]
  @type t :: %__MODULE__{executable: String.t(), args: [String.t()], env: atom() | nil}

  @doc "Describe a Mix invocation. Leave the environment unset to inherit the caller's."
  @spec mix(nonempty_list(String.t()), atom() | nil) :: t()
  def mix([_ | _] = args, env \\ nil), do: %__MODULE__{executable: "mix", args: args, env: env}
end
