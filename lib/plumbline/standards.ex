defmodule Plumbline.Standards do
  @moduledoc """
  Plumbline owns the order of cumulative standards. IDs are stable names for
  locks and commands. The order defines which checks a lock requires.
  Each check has a plan key, a CI task name and a repair.
  """

  @practices [
    api: "Public API",
    examples: "Executable examples",
    usage_rules: "Usage rules",
    components: "Fixed components",
    obligations: "Behavioral obligations",
    performance: "Load and benchmark"
  ]

  @doc "Return the independent steps in repair order, outside cumulative lock levels."
  @spec practices() :: keyword(String.t())
  def practices, do: @practices

  @ordered [
    {:build, "Build",
     [
       {:compile, "compile",
        "Resolve errors and warnings from mix compile --warnings-as-errors."},
       {:format, "format", "Run mix format and review the diff."},
       {:unused_deps, "deps.unlock",
        "Review unused entries with mix deps.unlock --check-unused."},
       {:xref, "xref",
        "Break cycles reported by mix xref graph --format cycles --label compile-connected."}
     ]},
    {:readable, "Readable",
     [
       {:credo, "credo", "Resolve the findings from mix credo --strict."},
       {:maintainability, "credo.extra",
        "Resolve the credo.extra findings from the enabled rule packs."}
     ]},
    {:tested, "Tested",
     [
       {:coverage, "coverage",
        "Check failing tests with mix test before measuring coverage again."}
     ]},
    {:documented, "Documented",
     [
       {:doctor, "doctor", "Add the missing docs, specs or struct types listed by doctor."},
       {:package_rules, "plumbline.package_rules",
        "Inspect module groups, guides and examples with mix plumbline.package_rules."},
       {:inventory, "plumbline.inventory",
        "Inspect components, usage rules and performance suites with mix plumbline.inventory."}
     ]},
    {:type_checked, "Type checked",
     [
       {:dialyzer, "dialyzer",
        "Resolve warnings and unused filters from mix dialyzer --list-unused-filters."}
     ]}
  ]

  @entries Enum.map(@ordered, fn {id, title, checks} ->
             %{id: id, title: title, checks: checks}
           end)
  @keys for entry <- @entries, {key, _, _} <- entry.checks, uniq: true, do: key
  @owners for entry <- @entries, {_, task, _} <- entry.checks, into: %{}, do: {task, entry.id}
  @names Map.new(@entries, &{Atom.to_string(&1.id), &1.id})
  @titles Map.new(@entries, &{&1.id, &1.title})
  @order @entries |> Enum.map(& &1.id) |> Enum.with_index() |> Map.new()

  @type entry :: %{
          id: atom(),
          title: String.t(),
          checks: [{atom(), String.t(), String.t()}]
        }

  @doc "Return the standards in the order a package must meet them."
  @spec ordered() :: [entry()]
  def ordered, do: @entries

  @doc "Return each built-in plugin once in standard order."
  @spec keys() :: [atom()]
  def keys, do: @keys

  @doc "Resolve a stable name without creating atoms from user input."
  @spec resolve(String.t() | atom()) :: atom() | nil
  def resolve(name) when is_atom(name), do: resolve(Atom.to_string(name))
  def resolve(name), do: Map.get(@names, name)

  @doc "Return the standard's display name."
  @spec title(atom() | nil) :: String.t()
  def title(nil), do: "none"
  def title(id), do: Map.fetch!(@titles, id)

  @doc "Return the standard that owns a task. Standalone checks have no owner."
  @spec owner(String.t()) :: atom() | nil
  def owner(task), do: Map.get(@owners, task)

  @doc "Check whether a standard includes the required standard."
  @spec covers?(atom() | nil, atom() | nil) :: boolean()
  def covers?(_, nil), do: true
  def covers?(nil, _), do: false
  def covers?(through, required), do: Map.fetch!(@order, through) >= Map.fetch!(@order, required)

  @doc "Check whether the cumulative standard includes the given task."
  @spec includes?(atom() | nil, String.t()) :: boolean()
  def includes?(through, task) do
    case owner(task) do
      nil -> false
      required -> covers?(through, required)
    end
  end

  @doc "Keep standalone checks and API contracts mandatory at every standard."
  @spec advisory?(String.t(), atom() | nil) :: boolean()
  def advisory?(task, protected),
    do: not is_nil(protected) and not covers?(protected, owner(task))
end
