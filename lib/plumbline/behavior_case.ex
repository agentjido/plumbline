defmodule Plumbline.BehaviorCase do
  @moduledoc """
  Link ordinary ExUnit tests to named requirements and Gherkin scenarios.
  The test body supplies the assertions. Feature text is never evaluated.
  """
  defmacro __using__(opts) do
    quote do
      use ExUnit.Case, unquote(opts)
      import Plumbline.BehaviorCase, only: [requirement: 2, scenario: 3]
    end
  end

  @doc "Test a requirement by its exact name."
  defmacro requirement(name, do: body) when is_binary(name) do
    quote do
      @tag requirement: unquote(name)
      test unquote("requirement " <> name), do: unquote(body)
    end
  end

  @doc "Test a scenario by its feature title and scenario title."
  defmacro scenario(feature, name, do: body) when is_binary(feature) and is_binary(name) do
    quote do
      @tag feature: unquote(feature), scenario: unquote(name)
      test unquote(feature <> " / " <> name), do: unquote(body)
    end
  end
end
