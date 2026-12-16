defmodule Mix.Tasks.Plumbline.PackageRules do
  use Mix.Task
  alias Plumbline.Plugins.PackageRules

  @shortdoc "Check module groups, guide navigation and example layout"
  @moduledoc "Inspect the current Mix project without building docs or running example scripts."
  @requirements ["compile"]
  @impl true
  @spec run([String.t()]) :: :ok
  def run([]) do
    case PackageRules.current() do
      [] -> Mix.shell().info("Package structure passed.")
      issues -> Mix.raise(Enum.join(issues, "\n"))
    end
  end

  def run(_), do: Mix.raise("Usage: mix plumbline.package_rules")
end
