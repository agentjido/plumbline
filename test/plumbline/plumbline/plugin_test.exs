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
    @callback check(keyword()) :: check()
    @optional_callbacks check: 1
  end
end
