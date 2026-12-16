# Preserve the module name used by existing callers.
# credo:disable-for-next-line CredoNaming.Check.Consistency.ModuleFilename
defmodule Plumbline.Plugin.Context do
  @moduledoc "Project facts shared by checks during one planning pass."

  @enforce_keys [:root, :env, :deps, :project]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          root: Path.t(),
          env: atom(),
          deps: [atom()],
          project: keyword()
        }

  @doc "Read the active Mix project and its direct dependencies."
  @spec current() :: t()
  def current do
    %__MODULE__{
      root: File.cwd!(),
      env: Mix.env(),
      deps: Mix.Project.deps_paths(depth: 1) |> Map.keys() |> Enum.sort(),
      project: Mix.Project.config()
    }
  end
end
