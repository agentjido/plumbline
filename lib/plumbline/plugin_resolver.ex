defmodule Plumbline.PluginResolver do
  @moduledoc "Validate one implementation of Plumbline.Plugin before any child starts."

  alias Plumbline.Catalog
  alias Plumbline.Contract.{Context, Spec}

  @doc "Select a plan or adapt a simple command. Never fall back from an invalid plan."
  @spec resolve(atom(), keyword(), Context.t()) ::
          Spec.t() | {:disabled, String.t()}
  def resolve(name, opts, context) do
    provider = Catalog.module(name)

    Context.load_module?(context, provider)

    cond do
      function_exported?(provider, :plan, 2) ->
        plan(provider, context, opts)

      function_exported?(provider, :check, 0) ->
        check(provider, opts)

      true ->
        Mix.raise(
          "Unknown Plumbline plugin #{inspect(name)}. Expected plan/2 or check/0. Compile local modules with mix compile."
        )
    end
  end

  defp plan(provider, context, opts) do
    case provider.plan(context, opts) do
      {:ok, %Spec{} = spec} ->
        Spec.validate!(spec, provider)

      {:disabled, reason} when is_binary(reason) and reason != "" ->
        {:disabled, reason}

      {:error, reason} when is_binary(reason) and reason != "" ->
        Mix.raise("#{inspect(provider)}: #{reason}")

      _ ->
        Mix.raise("Invalid plan from #{inspect(provider)}.")
    end
  end

  defp check(provider, opts) do
    if opts != [] and function_exported?(provider, :check, 1) do
      normalize(provider.check(opts), provider, [])
    else
      normalize(provider.check(), provider, opts)
    end
  end

  defp normalize({_, _} = command, provider, []),
    do: Spec.validate!(Spec.command(command), provider)

  defp normalize(_, provider, []), do: invalid!(provider)

  defp normalize(_, provider, _),
    do: Mix.raise("Unsupported .plumbline.exs settings for #{inspect(provider)}.")

  @spec invalid!(module()) :: no_return()
  defp invalid!(provider),
    do: Mix.raise("Invalid check from #{inspect(provider)}. See Plumbline.Plugin.check/0.")
end
