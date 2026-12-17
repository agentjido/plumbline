defmodule Plumbline.Plugin do
  @moduledoc """
  Describe one project check. Implement `plan/2` for a command with
  declared inputs, settings or output, or `check/0` for a simple command.
  Plumbline uses `plan/2` when both are present.

  The resolver requires one of these callbacks before execution.
  A focused run uses the planned command unless the plugin supplies
  its own focused/3 callback. During CI, the runner owns
  process creation, identity, result files and exit status. A decoder can
  add observations but cannot clear a failure.
  """

  alias Plumbline.Contract.{Context, Execution, Observation, Spec}
  alias Plumbline.PluginResolver

  @type command :: {nonempty_list(String.t()), String.t()}

  @doc "Return Mix arguments and a description."
  @callback check() :: command()

  @doc "Apply settings from .plumbline.exs. Validate the options before using them."
  @callback check(keyword()) :: command()

  @doc "Validate the options and describe this check without running it."
  @callback plan(Context.t(), keyword()) ::
              {:ok, Spec.t()} | {:disabled, String.t()} | {:error, String.t()}

  @doc "Extract measurements and findings. An error fails the check."
  @callback decode(Spec.t(), Execution.t()) ::
              {:ok, Observation.t()} | {:error, String.t()}

  @doc "Describe the check in a report. A disabled check receives nil."
  @callback detail(map() | nil) :: String.t()

  @doc "Run only this check for the requested key, specification and agent mode."
  @callback focused(atom(), Spec.t() | nil, boolean()) :: :ok

  @doc "Explain an unmet standard using the plan entry, result and approved floor."
  @callback gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil

  @doc "Describe the configured target before execution."
  @callback progress(Spec.t()) :: String.t()

  @doc "Summarize the repairs for this check."
  @callback summary([String.t()]) :: String.t()

  @optional_callbacks check: 0,
                      check: 1,
                      plan: 2,
                      decode: 2,
                      detail: 1,
                      focused: 3,
                      gap: 3,
                      progress: 1,
                      summary: 1

  @doc "Return a command for a required plugin."
  @spec resolve(atom(), keyword()) :: command()
  def resolve(name, settings \\ []) do
    case PluginResolver.resolve(name, settings, Context.current()) do
      %Spec{args: args, description: text} -> {args, text}
      {:disabled, reason} -> Mix.raise("Required #{inspect(name)} is disabled: #{reason}")
    end
  end
end
