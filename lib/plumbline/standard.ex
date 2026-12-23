defmodule Plumbline.Standard do
  @moduledoc """
  Compose checks and standards in declaration order. Nest a standard to give
  its checks a new parent. Extend a standard to keep its existing check IDs.
  Both operations preserve fact keys, so several checks can share a reading.
  Each prerequisite must appear before the check that requires it.

      alias Plumbline.{Check, Standard}

      api = Standard.new!("api", [Check.new!("ready", "up", equals: true)])
      service = Standard.new!("service", [api])
      Standard.extend!(service, [
        Check.new!("fast", "ms", max: 100, requires: ["api.ready"])
      ])

  The resulting IDs are `service.api.ready` and `service.fast`.
  """

  alias Plumbline.Check

  @enforce_keys [:id, :checks]
  defstruct @enforce_keys
  @type t :: %__MODULE__{id: String.t(), checks: [Check.t()]}
  @type member :: Check.t() | t()

  @doc "Nest standards in declaration order. Prefix each check and prerequisite with its enclosing ID."
  @spec new!(String.t(), [member()]) :: t()
  def new!(id, [_ | _] = members) when is_binary(id) do
    unless Regex.match?(~r/\A[a-zA-Z][\w-]*\z/, id),
      do: raise(ArgumentError, "invalid standard ID")

    extend!(%__MODULE__{id: id, checks: []}, members)
  end

  def new!(_, _), do: raise(ArgumentError, "expected a named standard with checks")

  @doc "Append checks or nested standards. New prerequisites can refer to earlier members."
  @spec extend!(t(), [member()]) :: t()
  def extend!(%__MODULE__{id: id} = standard, members) when is_list(members) do
    additions =
      for member <- members, step <- checks(member) do
        %{step | id: id <> "." <> step.id, requires: Enum.map(step.requires, &(id <> "." <> &1))}
      end

    validate!(%{standard | checks: standard.checks ++ additions})
  end

  defp checks(%Check{} = check), do: [check]
  defp checks(%__MODULE__{id: id, checks: checks}) when is_binary(id), do: checks
  defp checks(_), do: raise(ArgumentError, "expected a check or nested standard")

  @doc false
  @spec validate!(t()) :: t()
  def validate!(%__MODULE__{checks: checks} = standard) do
    ids = Map.new(checks, &{&1.id, true})
    if map_size(ids) != length(checks), do: raise(ArgumentError, "duplicate check ID")

    _seen = Enum.reduce(checks, %{}, &validate_step(&1, &2, ids))
    standard
  end

  defp validate_step(check, seen, ids) do
    Enum.each(check.requires, fn id ->
      unless is_map_key(seen, id), do: invalid!(check.id, id, ids)
    end)

    Map.put(seen, check.id, true)
  end

  defp invalid!(id, id, _),
    do: raise(ArgumentError, "Invalid standard. #{id} cannot require itself.")

  defp invalid!(id, dep, ids) when is_map_key(ids, dep),
    do: raise(ArgumentError, "Invalid standard. #{id} requires #{dep}. Move #{dep} before #{id}.")

  defp invalid!(id, dep, _),
    do:
      raise(
        ArgumentError,
        "Invalid standard. #{id} has an unknown prerequisite. Add #{dep} before #{id}."
      )
end
