defmodule Plumbline.Check do
  @moduledoc "A named expectation about one fact. Several checks can share that fact."
  alias Plumbline.Measurement

  @enforce_keys [:id, :fact, :rule]
  defstruct @enforce_keys ++
              [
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
          severity: :critical | :warning | :info,
          unit: String.t() | nil,
          requires: [String.t()],
          repairable: boolean(),
          metadata: map()
        }

  @doc """
  Declare an inclusive bound, equality or strict improvement over a previous value.
  Use `requires` for paths to earlier checks. `repairable` only enables a plan suggestion.

  Use `:required` to use the fact path as the check ID.
  Set `:label` to a nonblank, single-line string to name the check in the
  text report. The command and its arguments stay in the JSON evidence.
  """
  @spec new!(:required | String.t(), String.t(), keyword()) :: t()
  def new!(:required, fact, opts) when is_binary(fact), do: new!(fact, fact, opts)

  def new!(:goal, _, _),
    do: raise(ArgumentError, "remove :goal or use :required to enforce this rule")

  def new!(id, fact, opts) do
    if not Keyword.keyword?(opts) or length(opts) != map_size(Map.new(opts)),
      do: raise(ArgumentError, "expected unique check options")

    if Keyword.has_key?(opts, :required),
      do: raise(ArgumentError, "remove the :required option. Each configured check is required")

    {label, opts} = Keyword.split(opts, [:label])
    {fields, rule} = Keyword.split(opts, [:severity, :unit, :requires, :repairable])
    rule = Map.new(rule)
    Measurement.validate!(rule)

    check =
      struct!(__MODULE__, [id: id, fact: fact, rule: rule, metadata: metadata(label)] ++ fields)

    validate!(check)
  end

  defp metadata([]), do: %{}

  defp metadata(label: label) do
    unless is_binary(label) and String.valid?(label) and String.trim(label) != "" and
             not Regex.match?(~r/\R/u, label),
           do: raise(ArgumentError, "expected a nonblank, single-line label")

    %{label: label}
  end

  defp validate!(check) do
    unless path?(check.id) and fact?(check.fact),
      do: raise(ArgumentError, "expected a check path and a fact name")

    unless is_boolean(check.repairable) and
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
