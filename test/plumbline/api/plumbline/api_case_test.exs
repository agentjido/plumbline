defmodule Plumbline.Api.Plumbline.APICaseTest do
  use Plumbline.APICase, async: true

  public_api Plumbline.APICase do
    @spec diff(module(), String.t()) :: [String.t()]
    @macro __using__(keyword()) :: Macro.t()
    @macro public_api(Macro.t(), keyword()) :: Macro.t()
  end
end
