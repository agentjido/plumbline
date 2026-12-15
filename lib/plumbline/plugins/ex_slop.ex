defmodule Plumbline.Plugins.ExSlop do
  @moduledoc "Selected ex_slop checks by Danila Poyarkov. See docs/credo.md for credits."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :ex_slop,
     [
       ExSlop.Check.Warning.BlanketRescue,
       ExSlop.Check.Warning.PathExpandPriv,
       ExSlop.Check.Warning.DualKeyAccess,
       ExSlop.Check.Refactor.WithIdentityElse,
       ExSlop.Check.Refactor.IdentityMap,
       ExSlop.Check.Refactor.UseMapJoin,
       ExSlop.Check.Refactor.GraphemesLength,
       ExSlop.Check.Refactor.LengthInGuard,
       ExSlop.Check.Readability.NarratorDoc,
       ExSlop.Check.Readability.StepComment
     ]}
  end
end
