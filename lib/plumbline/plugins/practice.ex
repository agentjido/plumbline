defmodule Plumbline.Plugins.Practice do
  @moduledoc "Build one independent step from validated package requirements."
  @behaviour Plumbline.Plugin

  alias Plumbline.API
  alias Plumbline.Configuration
  alias Plumbline.Plugin.{Context, Spec}
  alias Plumbline.Plugins.Inventory
  alias Plumbline.Standards

  @doc "Use configured requirements directly for a focused practice check."
  @spec focused(String.t(), boolean()) :: :ok
  def focused(name, agent) do
    key = Plumbline.Practices.resolve(name)

    required =
      case List.keyfind(Plumbline.Plan.current(), key, 0) do
        {_, _, %Spec{settings: %{required: names}}} -> names
        _ -> []
      end

    Plumbline.Practices.execute(key, required, agent)
  end

  @doc "Plan opt-in practices. The presence of contract files always activates API checks."
  @spec entries(keyword(), Context.t()) :: [{atom(), String.t(), Spec.t()}]
  def entries(overrides, context) do
    Enum.flat_map(Standards.practices(), fn {key, _} ->
      case Configuration.setting(key, false, "explicit opt-in", overrides) do
        {true, opts, reason} ->
          {:ok, spec} = plan(context, [step: key] ++ opts)
          [{key, reason, spec}]

        {false, _, _} when key == :api ->
          contracts()

        _ ->
          []
      end
    end)
  end

  defp contracts do
    case API.files() do
      [] ->
        []

      files ->
        paths = Enum.map(files, &elem(&1, 0))

        spec = %Spec{
          args: ["plumbline.api.check" | paths],
          description: "public API contracts",
          env: test_env()
        }

        [{:api, "test/plumbline", spec}]
    end
  end

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    spec = Spec.command(check(opts))
    env = if opts[:step] == :api, do: test_env(), else: []
    inputs = if opts[:step] == :components, do: Inventory.pages(), else: :project
    {:ok, %{spec | inputs: inputs, env: env, settings: Map.new(opts)}}
  end

  defp test_env, do: [{"MIX_ENV", "test"}, {"PLUMBLINE_BASE_LOCK", nil}]

  @impl true
  @spec check() :: no_return()
  def check, do: Mix.raise("Select a step in .plumbline.exs.")

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts) do
    {key, rest} = Keyword.pop!(opts, :step)
    title = Keyword.fetch!(Standards.practices(), key)
    allowed = if key in [:api, :components, :obligations], do: [required: []], else: []
    ids = Keyword.get(Keyword.validate!(rest, allowed), :required, [])

    unless is_list(ids) and Enum.all?(ids, &(is_binary(&1) and String.trim(&1) != "")) do
      Mix.raise("Expected required names for #{key} in .plumbline.exs.")
    end

    {["plumbline.step", to_string(key), JSON.encode!(Enum.sort(Enum.uniq(ids)))], title}
  end
end
