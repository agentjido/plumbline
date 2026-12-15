defmodule Plumbline.PlumblineTest do
  use Plumbline.APICase, async: true

  public_api Plumbline do
    @spec checks() :: [Plumbline.Plugin.command()]
    @spec checks([atom()]) :: [Plumbline.Plugin.command()]
    @spec ci() :: Plumbline.Ladder.report()
    @spec climb() :: String.t()
    @spec climb(keyword()) :: String.t() | {:ok, String.t()} | {:error, String.t()}
    @spec credo_rules() :: [{module(), keyword()}]
    @spec credo_rules([atom()]) :: [{module(), keyword()}]
    @spec name([String.t(), ...]) :: String.t()
    @spec report() :: Plumbline.Ladder.report()
    @function review: 1
    @spec review(([String.t()] -> non_neg_integer()), Plumbline.Plan.t()) :: [String.t()]
    @spec rules_for(Plumbline.Plan.t()) :: [{module(), keyword()}]
  end
end
