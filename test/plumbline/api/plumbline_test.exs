defmodule Plumbline.Api.PlumblineTest do
  use Plumbline.APICase, async: true

  public_api Plumbline do
    @function assess: 2
    @spec assess(Plumbline.Standard.t(), map(), keyword()) :: Plumbline.Assessment.t()
  end
end
