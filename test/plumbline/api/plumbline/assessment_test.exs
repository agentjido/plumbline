defmodule Plumbline.Api.Plumbline.AssessmentTest do
  use Plumbline.APICase, async: true

  public_api Plumbline.Assessment do
    @struct [errors: :required, results: :required, standard: :required]
    @type t() :: %Plumbline.Assessment{errors: map(), results: [map()], standard: String.t()}
    @function climb: 1
    @spec climb(t(), keyword()) :: [map()]
    @spec met?(t()) :: boolean()
    @spec passed?(t()) :: boolean()
  end
end
