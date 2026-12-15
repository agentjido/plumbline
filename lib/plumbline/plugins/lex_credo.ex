defmodule Plumbline.Plugins.LexCredo do
  @moduledoc "Selected lex_credo checks by Sippy BV. See docs/credo.md for credits."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :lex_credo,
     [
       LexCredo.Check.Warning.NoProcessSleepInTests,
       LexCredo.Check.Warning.UseStartSupervised,
       LexCredo.Check.Warning.NoEnumAllAssert,
       LexCredo.Check.Warning.NonBooleanWithStrictOperator
     ]}
  end
end
