# Preserve the module name used by existing callers.
# credo:disable-for-next-line CredoNaming.Check.Consistency.ModuleFilename
defmodule Plumbline.Plugin.Resolver do
  @moduledoc "Validate one implementation of Plumbline.Plugin before any child starts."

  alias Plumbline.Catalog
  alias Plumbline.Credo
  alias Plumbline.Plugin.{Context, Spec}

  @doc "Select a plan or adapt a simple command. Never fall back from an invalid plan."
  @spec resolve(atom(), keyword(), Context.t()) ::
          Spec.t() | Credo.pack() | {:disabled, String.t()}
  def resolve(name, opts, context) do
    provider = Catalog.module(name)

    unless Code.ensure_loaded?(provider), do: load_project_module(provider, context.project)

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

  # A dependency task can start before Mix adds the host's ebin directory.
  # Only expose an existing build. A read-only report must not compile the host.
  defp load_project_module(provider, project) do
    if project[:app] do
      directory = Mix.Project.compile_path(project)
      beam = Path.join(directory, Atom.to_string(provider) <> ".beam")
      File.regular?(beam) and Code.append_path(directory) and Code.ensure_loaded?(provider)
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

  defp normalize({:credo, app, [_ | _] = rules} = pack, provider, opts) when is_atom(app) do
    unless Enum.all?(rules, &is_atom/1), do: invalid!(provider)
    if opts == [], do: pack, else: Credo.configure(pack, opts)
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
