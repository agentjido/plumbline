# Adapted from Covenant 0.2.0. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Plugins.Mutation.Mutant do
  @moduledoc false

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
          replacement: Macro.t()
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
    modules: []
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
      "function" => mutant.function
    }
    |> then(fn map ->
      if length(mutant.modules) > 1, do: Map.put(map, "modules", mutant.modules), else: map
    end)
  end
end
