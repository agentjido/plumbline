defmodule Plumbline.Plugins.Reach do
  @moduledoc "Run Reach when the project declares it as a direct dependency."
  @behaviour Plumbline.Plugin

  alias Plumbline.Contract.{Context, Spec}
  alias Plumbline.Digest

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    Keyword.validate!(opts, [])
    {:ok, %{Spec.command(check()) | settings: %{config: Digest.files([".reach.exs"])}}}
  end

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: {~w(reach.check --arch), "no architecture violations"}
end
