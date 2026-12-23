defmodule Plumbline.Api.Plumbline.CheckTest do
  use Plumbline.APICase, async: true

  public_api Plumbline.Check do
    @struct [
      fact: :required,
      id: :required,
      repairable: :optional,
      required: :optional,
      requires: :optional,
      rule: :required,
      severity: :optional,
      unit: :optional
    ]
    @type t() :: %Plumbline.Check{
            fact: String.t(),
            id: String.t(),
            repairable: boolean(),
            required: boolean(),
            requires: [String.t()],
            rule: Plumbline.Measurement.rule(),
            severity: :critical | :warning | :info,
            unit: String.t() | nil
          }
    @spec new!(String.t(), String.t(), keyword()) :: t()
  end
end
