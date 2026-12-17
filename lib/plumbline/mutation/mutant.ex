# Adapted from Covenant 0.2.0. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Mutation.Mutant do
  @moduledoc "One change to an expression and the result of testing it. The AST stays in the worker."

  @type operator ::
          :boolean_flip
          | :comparison_swap
          | :arithmetic_swap
          | :logical_swap
          | :condition_negate
          | :statement_removal
          | :return_nil
          | :integer_shift
          | :string_empty
          | :guard_removal
          | :clause_removal
          | :element_removal
          | :ecto_where_removal

  @type verdict :: :killed | :survived | :timeout | :invalid

  @type t :: %__MODULE__{
          id: String.t() | nil,
          file: Path.t(),
          line: pos_integer(),
          column: pos_integer(),
          operator: operator(),
          from: String.t(),
          to: String.t(),
          module: String.t() | nil,
          modules: [String.t()],
          function: String.t() | nil,
          index: pos_integer(),
          replacement: Macro.t() | nil,
          verdict: verdict() | nil,
          killed_by: [String.t()],
          obligations: [String.t()],
          timeouts: [String.t()],
          reason: String.t() | nil,
          credit: :exact
        }

  @enforce_keys [:file, :line, :column, :operator, :from, :to, :index]
  defstruct [
    :id,
    :file,
    :line,
    :column,
    :operator,
    :from,
    :to,
    :module,
    :function,
    :index,
    :replacement,
    :verdict,
    :reason,
    modules: [],
    killed_by: [],
    obligations: [],
    timeouts: [],
    credit: :exact
  ]

  @operators ~w(boolean_flip comparison_swap arithmetic_swap logical_swap condition_negate
    statement_removal return_nil integer_shift string_empty guard_removal clause_removal
    element_removal ecto_where_removal)a

  @doc false
  @spec modules(t()) :: [String.t()]
  def modules(%{modules: [_ | _] = modules}), do: modules
  def modules(%{module: module}), do: List.wrap(module)

  @doc "Every operator, in the order variants are generated at a node."
  @spec operators() :: [operator()]
  def operators, do: @operators

  @doc "The location key used by survivor annotations: `file:line:column`."
  @spec at(t()) :: String.t()
  def at(%__MODULE__{file: file, line: line, column: column}), do: "#{file}:#{line}:#{column}"

  @doc "The change as one line: `` `from` → `to` ``."
  @spec mutation(t()) :: String.t()
  def mutation(%__MODULE__{from: from, to: to}), do: "`#{from}` → `#{to}`"

  @doc "The JSON-ready map (no AST, no timing)."
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = mutant) do
    %{
      "id" => mutant.id,
      "at" => at(mutant),
      "file" => mutant.file,
      "line" => mutant.line,
      "column" => mutant.column,
      "operator" => Atom.to_string(mutant.operator),
      "from" => mutant.from,
      "to" => mutant.to,
      "module" => mutant.module,
      "function" => mutant.function,
      "verdict" => mutant.verdict && Atom.to_string(mutant.verdict),
      "obligations" => mutant.obligations,
      "killed_by" => mutant.killed_by,
      "timeouts" => mutant.timeouts,
      "reason" => mutant.reason,
      "credit" => Atom.to_string(mutant.credit)
    }
    |> then(fn map ->
      if length(mutant.modules) > 1, do: Map.put(map, "modules", mutant.modules), else: map
    end)
  end
end
