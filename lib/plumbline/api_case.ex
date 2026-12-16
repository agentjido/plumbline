defmodule Plumbline.APICase do
  @moduledoc """
  Define an ExUnit contract for the exact public shape of a compiled module.
  Start with `mix plumbline.api.generate MyModule` and review the generated test.
  """

  alias Plumbline.API

  @doc "Set up an ExUnit case and import public_api/2."
  @spec __using__(keyword()) :: Macro.t()
  defmacro __using__(opts) do
    quote do
      use ExUnit.Case, unquote(opts)
      import Plumbline.APICase, only: [public_api: 2]
    end
  end

  @doc "Check a literal declaration block without executing it or defining any functions."
  @spec public_api(Macro.t(), keyword()) :: Macro.t()
  defmacro public_api(module, do: block) do
    name = Macro.to_string(module)
    resolved = Macro.expand(module, __CALLER__)
    expected = Macro.to_string(block)
    path = Path.relative_to_cwd(__CALLER__.file)

    quote do
      @tag plumbline_api: unquote(path), plumbline_api_module: unquote(resolved)

      test unquote("public API of #{name}") do
        changes = Plumbline.APICase.diff(unquote(resolved), unquote(expected))

        if changes != [] do
          flunk(unquote("Public API changed for #{name}\n") <> Enum.join(changes, "\n"))
        end
      end
    end
  end

  @doc "List removed and added declarations relative to the reviewed contract."
  @spec diff(module(), String.t()) :: [String.t()]
  def diff(module, source) do
    expected = normalize(source)
    actual = module |> API.declarations() |> Enum.join("\n") |> normalize()
    removed = for item <- expected -- actual, do: "- " <> item
    added = for item <- actual -- expected, do: "+ " <> item
    removed ++ added
  end

  defp normalize(source) do
    source
    |> Code.string_to_quoted!()
    |> statements()
    |> Enum.map(fn item ->
      item
      |> Macro.postwalk(&canonical/1)
      |> Macro.to_string()
    end)
    |> Enum.sort()
  end

  defp statements({:__block__, _, entries}), do: entries
  defp statements(entry), do: [entry]

  defp canonical({:|, _, [left, right]}) do
    (alternatives(left) ++ alternatives(right))
    |> Enum.sort_by(&Macro.to_string/1, :desc)
    |> Enum.reduce(fn item, union -> {:|, [], [item, union]} end)
  end

  defp canonical(node), do: Macro.update_meta(node, fn _ -> [] end)

  defp alternatives({:|, _, [left, right]}), do: alternatives(left) ++ alternatives(right)
  defp alternatives(item), do: [item]
end
