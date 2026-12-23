defmodule Plumbline.Plugin do
  @moduledoc """
  Declare a check and its command, or several checks and one observation.
  Observers return facts and optional per-fact errors and evidence for Core.
  Use `requires: ["test"]` on a check to name a prerequisite in the same
  standard. Declare it first. Only a met prerequisite allows the dependent
  check to run. `--only` includes all declared prerequisites.
  Optionally implement `recommend/1` for a gap. Return a next step, or a
  next step and verification arguments. Return nil to use the default.
  Implement `prompt/1` to supply the agent's instructions. It receives the
  measured row and `:verify` arguments without raw evidence or errors.
  Return a complete prompt or nil for the default.
  """
  @type reading :: {map(), keyword()}
  @callback check() :: Plumbline.Check.t() | [Plumbline.Check.t()]
  @callback options!(keyword()) :: keyword()
  @callback command(keyword()) :: Plumbline.Command.t()
  @callback command() :: Plumbline.Command.t()
  @callback observe([String.t()], keyword()) :: reading()
  @callback recommend(map()) :: String.t() | {String.t(), [String.t()]} | nil
  @callback prompt(map()) :: String.t() | nil
  @optional_callbacks command: 0, command: 1, options!: 1, observe: 2, recommend: 1, prompt: 1

  @doc "Keep missing data distinct from a failed read."
  @spec result([String.t()], {:ok, map()} | {:error, term()}) :: reading()
  def result(keys, {:ok, values}), do: {Map.take(values, keys), []}
  def result(keys, {:error, reason}), do: {%{}, [errors: Map.new(keys, &{&1, reason})]}

  @doc "Join independent readings without overwriting facts or diagnostics."
  @spec combine([reading()]) :: reading()
  def combine(readings), do: Enum.reduce(readings, {%{}, []}, &merge_reading/2)

  defp merge_reading({values, opts}, {facts, acc}) do
    fields = Keyword.validate!(opts, [:errors, :evidence])
    keys = Map.keys(values) ++ Enum.flat_map(Keyword.values(fields), &Map.keys/1)
    previous = [facts | Keyword.values(acc)]

    for key <- keys, Enum.any?(previous, &Map.has_key?(&1, key)) do
      raise ArgumentError, "duplicate fact #{inspect(key)}"
    end

    {Map.merge(facts, values), Keyword.merge(acc, fields, fn _, a, b -> Map.merge(a, b) end)}
  end
end
