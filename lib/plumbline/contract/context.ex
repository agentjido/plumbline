defmodule Plumbline.Contract.Context do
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

  @doc "Load a module from the current code path or the existing project build without compiling."
  @spec load_module?(t(), module()) :: boolean()
  def load_module?(context, module) do
    Code.ensure_loaded?(module) or load_project_module?(context.project, module)
  end

  # A dependency task can start before Mix adds the host's ebin directory.
  defp load_project_module?(project, module) do
    if project[:app] do
      directory = Mix.Project.compile_path(project)
      beam = Path.join(directory, Atom.to_string(module) <> ".beam")
      File.regular?(beam) and Code.append_path(directory) and Code.ensure_loaded?(module)
    else
      false
    end
  end
end
