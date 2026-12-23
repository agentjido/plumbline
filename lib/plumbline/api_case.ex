defmodule Plumbline.APICase do
  @moduledoc """
  Check public declarations in ordinary ExUnit tests. Use literal, fully
  qualified module names so the public API check can read the same contracts.
  """
  alias Plumbline.API

  defmacro __using__(opts) do
    quote do
      use ExUnit.Case, unquote(opts)
      import Plumbline.APICase, only: [public_api: 2, internal: 1]
    end
  end

  @doc """
  Compare the reviewed declarations with the compiled public surface.

  Use `@deny assess: 1` to forbid an exported function or macro at one
  arity, or `@deny debug: :all` for every arity. This includes hidden exports.
  Use `@deny :hidden` to forbid all hidden functions and macros in this module,
  including callback implementations. Generated struct helpers are exempt.
  """
  defmacro public_api(module, do: block) do
    contract(module, API.contract(block), __CALLER__)
  end

  @doc "Require an existing module with @moduledoc false."
  defmacro internal(module), do: contract(module, :internal, __CALLER__)

  defp contract(module, expected, env) do
    name = API.module!(module)

    if name != Macro.expand(module, env),
      do: raise(ArgumentError, "use a fully qualified module name")

    quote do
      @tag plumbline_api: unquote(name)
      test unquote("API of #{inspect(name)}") do
        changes = API.changes(unquote(name), unquote(Macro.escape(expected)))
        if changes != [], do: flunk(Enum.join(changes, "\n"))
      end
    end
  end
end
