defmodule Plumbline.Api.Plumbline.PluginTest do
  use Plumbline.APICase, async: true

  public_api Plumbline.Plugin do
    @type command() :: {[String.t(), ...], String.t()}
    @function resolve: 1
    @spec resolve(atom(), keyword()) :: command()
    @callback check() :: command()
    @optional_callbacks check: 0
    @callback check(keyword()) :: command()
    @optional_callbacks check: 1
    @callback decode(Plumbline.Contract.Spec.t(), Plumbline.Contract.Execution.t()) ::
                {:ok, Plumbline.Contract.Observation.t()} | {:error, String.t()}
    @optional_callbacks decode: 2
    @callback detail(map() | nil) :: String.t()
    @optional_callbacks detail: 1
    @callback focused(atom(), Plumbline.Contract.Spec.t() | nil, boolean()) :: :ok
    @optional_callbacks focused: 3
    @callback gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil
    @optional_callbacks gap: 3
    @callback plan(Plumbline.Contract.Context.t(), keyword()) ::
                {:ok, Plumbline.Contract.Spec.t()}
                | {:disabled, String.t()}
                | {:error, String.t()}
    @optional_callbacks plan: 2
    @callback progress(Plumbline.Contract.Spec.t()) :: String.t()
    @optional_callbacks progress: 1
    @callback summary([String.t()]) :: String.t()
    @optional_callbacks summary: 1
  end
end
