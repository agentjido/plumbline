defmodule Plumbline.Plugin.Resolver do
  @moduledoc "Validate one implementation of Plumbline.Plugin before any child starts."

  alias Plumbline.Credo
  alias Plumbline.Plugin
  alias Plumbline.Plugin.{Context, Spec}

  @doc "Select a plan or adapt a simple command. Never fall back from an invalid plan."
  @spec resolve(atom(), keyword(), Context.t()) ::
          Spec.t() | Credo.pack() | {:disabled, String.t()}
  def resolve(name, opts, context) do
    provider = Plugin.module(name)

    unless Code.ensure_loaded?(provider) or load_project_module(provider, context.project),
      do: missing!(name)

    cond do
      function_exported?(provider, :plan, 2) -> plan(provider, context, opts)
      function_exported?(provider, :check, 0) -> check(provider, opts)
      true -> missing!(name)
    end
  end

  # A dependency task can start before Mix adds the host's ebin directory.
  # Only expose an existing build. A read-only report must not compile the host.
  defp load_project_module(provider, project) do
    if project[:app] do
      directory = Mix.Project.compile_path(project)
      beam = Path.join(directory, Atom.to_string(provider) <> ".beam")
      File.regular?(beam) and Code.append_path(directory) and Code.ensure_loaded?(provider)
    else
      false
    end
  end

  @spec missing!(atom()) :: no_return()
  defp missing!(name) do
    Mix.raise(
      "Unknown Plumbline plugin #{inspect(name)}. Expected plan/2 or check/0. Compile local modules with mix compile."
    )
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
    case configure(provider, opts) do
      {:credo, app, [_ | _] = rules} = pack when is_atom(app) ->
        if Enum.all?(rules, &is_atom/1), do: pack, else: invalid!(provider)

      {_, _} = command ->
        Spec.validate!(Spec.command(command), provider)

      _ ->
        invalid!(provider)
    end
  end

  @spec invalid!(module()) :: no_return()
  defp invalid!(provider),
    do: Mix.raise("Invalid check from #{inspect(provider)}. See Plumbline.Plugin.check/0.")

  defp configure(plugin, []), do: plugin.check()

  defp configure(plugin, settings) do
    if function_exported?(plugin, :check, 1) do
      plugin.check(settings)
    else
      case plugin.check() do
        {:credo, _, _} = pack -> Credo.configure(pack, settings)
        _ -> Mix.raise("Unsupported .plumbline.exs settings for #{inspect(plugin)}.")
      end
    end
  end
end
