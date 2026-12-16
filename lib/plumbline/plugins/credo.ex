defmodule Plumbline.Plugins.Credo do
  @moduledoc "Run strict Credo with the host configuration."
  @behaviour Plumbline.Plugin

  alias Plumbline.Plugin.{Context, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    command = check(opts)
    {:ok, %{Spec.command(command) | settings: %{strict: Keyword.get(opts, :strict, true)}}}
  end

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: check([])

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    case Keyword.validate!(opts, strict: true)[:strict] do
      true -> {~w(credo --strict), "strict"}
      false -> {~w(credo), "project defaults"}
      _ -> Mix.raise("Expected a boolean for credo strict.")
    end
  end
end
