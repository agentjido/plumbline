defmodule Plumbline.Plugins.PackageRules do
  @moduledoc "Check documentation navigation and example layout without executing examples."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check,
    do: {["plumbline.package_rules"], "module groups, guide navigation and example layout"}
end
