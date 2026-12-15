defmodule Plumbline.Plugins.OeditusCredo do
  @moduledoc "Selected oeditus_credo checks by Oeditus. See docs/credo.md for credits."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :oeditus_credo,
     [
       OeditusCredo.Check.Refactoring.AvoidUnawaitedTaskAsync,
       OeditusCredo.Check.Refactoring.PreferTaggedTuplesForErrors,
       OeditusCredo.Check.Refactoring.PreferListPrepend,
       OeditusCredo.Check.Refactoring.PreferStringBoundariesOverRegex,
       OeditusCredo.Check.Security.UnsafeDeserialization
     ]}
  end
end
