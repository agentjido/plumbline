# Preserve the module name used by existing callers.
# credo:disable-for-next-line CredoNaming.Check.Consistency.ModuleFilename
defmodule Plumbline.Plugin.Execution do
  @moduledoc "Exit status, captured output and result file contents for one child process."

  @enforce_keys [:exit_code]
  defstruct [:exit_code, :output, :result_file]

  @type t :: %__MODULE__{
          exit_code: non_neg_integer(),
          output: binary() | nil,
          result_file: binary() | nil
        }
end
