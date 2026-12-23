defmodule Plumbline.Standard do
  @moduledoc "Ordered checks with stable paths. A nested standard supplies a reusable set of checks."

  alias Plumbline.Check

  @enforce_keys [:id, :checks]
  defstruct @enforce_keys
  @type t :: %__MODULE__{id: String.t(), checks: [Check.t()]}

  @doc "Nest standards in declaration order. Prefix each check and prerequisite with its enclosing ID."
  @spec new!(String.t(), [Check.t() | t()]) :: t()
  def new!(id, [_ | _] = members) when is_binary(id) do
    unless Regex.match?(~r/\A[a-zA-Z][\w-]*\z/, id),
      do: raise(ArgumentError, "invalid standard ID")

    checks =
      for member <- members, step <- checks(member) do
        %{step | id: id <> "." <> step.id, requires: Enum.map(step.requires, &(id <> "." <> &1))}
      end

    paths = Map.new(checks, &{&1.id, &1.requires})
    if map_size(paths) != length(checks), do: raise(ArgumentError, "duplicate check ID")
    _visited = Enum.reduce(Map.keys(paths), %{}, &visit(&1, paths, &2))
    %__MODULE__{id: id, checks: checks}
  end

  def new!(_, _), do: raise(ArgumentError, "expected a named standard with checks")

  defp checks(%Check{} = check), do: [check]
  defp checks(%__MODULE__{id: id, checks: checks}) when is_binary(id), do: checks
  defp checks(_), do: raise(ArgumentError, "expected a check or nested standard")

  defp visit(id, paths, seen) do
    case seen[id] do
      :complete ->
        seen

      :active ->
        raise ArgumentError, "cyclic prerequisite #{id}"

      nil ->
        requires = Map.get(paths, id) || raise ArgumentError, "unknown prerequisite #{id}"
        seen = Enum.reduce(requires, Map.put(seen, id, :active), &visit(&1, paths, &2))
        Map.put(seen, id, :complete)
    end
  end
end
