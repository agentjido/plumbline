defmodule Plumbline.Plugin do
  @moduledoc """
  Describe one project check. Implement `plan/2` for a command with
  declared inputs, settings or output, or `check/0` for a simple command or
  Credo rule contribution. Plumbline uses `plan/2` when both are present.

  The resolver requires one of these callbacks before execution. Keep callbacks
  free of side effects. The runner owns process creation, identity, result files
  and exit status. A decoder can add observations but cannot clear a failure.
  """

  alias Plumbline.Catalog
  alias Plumbline.Plugin.{Context, Execution, Observation, Resolver, Spec}

  @type command :: {nonempty_list(String.t()), String.t()}
  @type check :: command() | {:credo, atom(), nonempty_list(module())}

  @doc "Return Mix arguments and a description or the source package and its Credo checks."
  @callback check() :: check()

  @doc "Apply settings from .plumbline.exs. Validate the options before using them."
  @callback check(keyword()) :: check()

  @doc "Validate the options and describe this check without running it."
  @callback plan(Context.t(), keyword()) ::
              {:ok, Spec.t()} | {:disabled, String.t()} | {:error, String.t()}

  @doc "Extract measurements and findings. An error fails the check."
  @callback decode(Spec.t(), Execution.t()) ::
              {:ok, Observation.t()} | {:error, String.t()}

  @optional_callbacks check: 0, check: 1, plan: 2, decode: 2

  @doc "List the optional packages with a curated selection of Credo rules."
  @spec credo_packages() :: [atom()]
  defdelegate credo_packages(), to: Catalog

  @doc "Resolve a built-in name or return the supplied plugin module."
  @spec module(term()) :: module()
  defdelegate module(plugin), to: Catalog

  @doc "Return a public command or rule contribution for a required plugin."
  @spec resolve(atom(), keyword()) :: check()
  def resolve(name, settings \\ []) do
    case Resolver.resolve(name, settings, Context.current()) do
      %Spec{args: args, description: text} -> {args, text}
      {:disabled, reason} -> Mix.raise("Required #{inspect(name)} is disabled: #{reason}")
      contribution -> contribution
    end
  end
end
