defmodule Plumbline.Credo.TestCalls do
  @moduledoc false
  # Test file selection follows LexCredo 0.5.0. See LICENSES/LexCredo-MIT.txt.

  @spec scan(Credo.SourceFile.t(), :all | :async, function()) :: list()
  def scan(file, scope, check) do
    path = file.filename

    if String.ends_with?(path, "_test.exs") or "test" in Path.split(path) do
      file
      |> Credo.Code.prewalk(fn node, issues -> visit(node, issues, scope, check) end)
      |> Enum.reverse()
    else
      []
    end
  end

  defp visit({:quote, _, _}, issues, _, _), do: {nil, issues}

  defp visit({:defmodule, _, [_, [do: body]]} = node, issues, :async, check) do
    extra =
      if async_case?(body) do
        Credo.Code.prewalk(body, fn inner, acc -> visit(inner, acc, :body, check) end)
      else
        []
      end

    {node, extra ++ issues}
  end

  defp visit({:defmodule, _, _}, issues, :body, _), do: {nil, issues}

  defp visit({{:., meta, [mod, fun]}, _, args} = node, issues, scope, check)
       when scope != :async and is_list(args) do
    case check.(module_name(mod), fun, meta[:line]) do
      nil -> {node, issues}
      issue -> {node, [issue | issues]}
    end
  end

  defp visit(node, issues, _, _), do: {node, issues}

  defp module_name({:__aliases__, _, [name]}), do: name
  defp module_name(:timer), do: :timer
  defp module_name(_), do: nil

  defp async_case?({:__block__, _, statements}), do: Enum.any?(statements, &async_case?/1)

  defp async_case?({:use, _, [{:__aliases__, _, [:ExUnit, :Case]}, opts]}) when is_list(opts),
    do: Keyword.get(opts, :async) == true

  defp async_case?(_), do: false
end
