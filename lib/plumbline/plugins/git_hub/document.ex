defmodule Plumbline.Plugins.GitHub.Document do
  @moduledoc false

  @compile {:no_warn_undefined, [:yamerl_parser, :yamerl_constr]}

  @doc "Check for the optional YAML parser before requesting a GitHub file."
  @spec available?() :: boolean()
  def available?, do: Code.ensure_loaded?(:yamerl_constr) and Code.ensure_loaded?(:yamerl_parser)

  @doc "Accept one mapping. Bound both the input and the expanded node count."
  @spec read(String.t()) :: map() | nil
  def read(text) when byte_size(text) <= 1_048_576 do
    {:ok, _} = Application.ensure_all_started(:yamerl)
    if String.contains?(text, "*"), do: :yamerl_parser.string(text, token_fun: &check_token/1)
    docs = :yamerl_constr.string(text, str_node_as_binary: true, map_node_format: :map)

    case docs do
      [doc] when is_map(doc) -> elem(normalize(doc, 30_000), 0)
      _ -> nil
    end
  catch
    _, _ -> nil
  end

  def read(_), do: nil

  defp check_token(token) when elem(token, 0) == :yamerl_alias, do: throw(:unsupported_alias)
  defp check_token(_), do: :ok

  defp normalize(_, budget) when budget <= 0, do: throw(:too_large)

  defp normalize(map, budget) when is_map(map) do
    {fields, left} =
      Enum.map_reduce(map, budget - 1, fn {k, v}, n when is_binary(k) or is_boolean(k) ->
        {value, remaining} = normalize(v, n - 1)
        {{k, value}, remaining}
      end)

    {Map.new(fields), left}
  end

  defp normalize(list, budget) when is_list(list),
    do: Enum.map_reduce(list, budget - 1, &normalize/2)

  defp normalize(:null, budget), do: {nil, budget - 1}
  defp normalize(value, budget), do: {value, budget - 1}
end
