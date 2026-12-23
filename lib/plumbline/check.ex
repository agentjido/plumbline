defmodule Plumbline.Check do
  @moduledoc "A named expectation about one fact. Several checks can share that fact."
  alias Plumbline.Measurement

  @enforce_keys [:id, :fact, :rule]
  defstruct @enforce_keys ++
              [
                required: true,
                severity: :warning,
                unit: nil,
                requires: [],
                repairable: false,
                metadata: %{}
              ]

  @type t :: %__MODULE__{
          id: String.t(),
          fact: String.t(),
          rule: Measurement.rule(),
          required: boolean(),
          severity: :critical | :warning | :info,
          unit: String.t() | nil,
          requires: [String.t()],
          repairable: boolean(),
          metadata: map()
        }

  @doc """
  Declare an inclusive bound, equality or strict improvement over a previous value.
  Use `requires` for paths to earlier checks. `repairable` only enables a plan suggestion.

  Use `:goal` or `:required` to use the fact path as the check ID.
  """
  @spec new!(:goal | :required | String.t(), String.t(), keyword()) :: t()
  def new!(kind, fact, opts) when kind in [:goal, :required] and is_binary(fact) do
    new!(fact, fact, [{:required, kind == :required} | opts])
  end

  def new!(id, fact, opts) do
    if not Keyword.keyword?(opts) or length(opts) != map_size(Map.new(opts)),
      do: raise(ArgumentError, "expected unique check options")

    {fields, rule} = Keyword.split(opts, [:required, :severity, :unit, :requires, :repairable])
    rule = Map.new(rule)
    Measurement.validate!(rule)
    check = struct!(__MODULE__, [id: id, fact: fact, rule: rule] ++ fields)
    validate!(check)
  end

  defp validate!(check) do
    unless path?(check.id) and fact?(check.fact),
      do: raise(ArgumentError, "expected a check path and a fact name")

    unless is_boolean(check.required) and is_boolean(check.repairable) and
             check.severity in [:critical, :warning, :info] and
             (is_nil(check.unit) or is_binary(check.unit)),
           do: raise(ArgumentError, "invalid check metadata")

    unless prerequisites?(check.requires),
      do: raise(ArgumentError, "expected unique prerequisite paths")

    check
  end

  defp fact?(name), do: is_binary(name) and String.trim(name) != ""

  defp prerequisites?(paths),
    do: is_list(paths) and Enum.all?(paths, &path?/1) and Enum.uniq(paths) == paths

  defp path?(id),
    do: is_binary(id) and Regex.match?(~r/\A[a-zA-Z][\w-]*(\.[a-zA-Z][\w-]*)*\z/, id)
end
