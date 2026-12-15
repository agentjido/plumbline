defmodule Plumbline.Plugins.JumpCredoChecks do
  @moduledoc "Selected jump_credo_checks checks by Jump. See docs/credo.md for credits."
  @behaviour Plumbline.Plugin

  @impl true
  @spec check() :: Plumbline.Plugin.check()
  def check do
    {:credo, :jump_credo_checks,
     [
       Jump.CredoChecks.AvoidLoggerConfigureInTest,
       Jump.CredoChecks.DoctestIExExamples,
       Jump.CredoChecks.UndeclaredExternalResource,
       Jump.CredoChecks.NoWordSigilInterpolation,
       Jump.CredoChecks.WeakAssertion
     ]}
  end
end
