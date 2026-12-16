defmodule Plumbline.Plumbline.PluginTest do
  use Plumbline.APICase, async: true

  public_api Plumbline.Plugin do
    @type check() :: command() | {:credo, atom(), [module(), ...]}
    @type command() :: {[String.t(), ...], String.t()}
    @spec credo_packages() :: [atom()]
    @spec module(term()) :: module()
    @function resolve: 1
    @spec resolve(atom(), keyword()) :: check()
    @callback check() :: check()
    @optional_callbacks check: 0
    @callback check(keyword()) :: check()
    @optional_callbacks check: 1
    @callback decode(Plumbline.Plugin.Spec.t(), Plumbline.Plugin.Execution.t()) ::
                {:ok, Plumbline.Plugin.Observation.t()} | {:error, String.t()}
    @optional_callbacks decode: 2
    @callback plan(Plumbline.Plugin.Context.t(), keyword()) ::
                {:ok, Plumbline.Plugin.Spec.t()} | {:disabled, String.t()} | {:error, String.t()}
    @optional_callbacks plan: 2
  end
end
