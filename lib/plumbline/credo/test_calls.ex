# LexCredo 0.5.0 notice for test file selection, sleep and supervision checks.
# MIT License
#
# Copyright (c) 2026 Sippy BV
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

defmodule Plumbline.Credo.TestCalls do
  @moduledoc false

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
