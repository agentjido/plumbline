defmodule Plumbline.Api.Plumbline.StandardTest do
  use Plumbline.APICase, async: true

  public_api Plumbline.Standard do
    @struct [checks: :required, id: :required]
    @type t() :: %Plumbline.Standard{checks: [Plumbline.Check.t()], id: String.t()}
    @spec new!(String.t(), [Plumbline.Check.t() | t()]) :: t()
  end
end
