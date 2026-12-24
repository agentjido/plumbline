defmodule Plumbline.API do
  @moduledoc false
  alias Code.Typespec

  @typep source :: module() | Path.t()
  @typep declarations :: [String.t()]
  @typep denial :: :hidden | {atom(), 0..255 | :all}
  @typep contract :: {declarations(), [denial()]}
  @typep surface :: declarations() | :internal | :missing

  @doc "Resolve a literal module alias without evaluating code from the contract file."
  @spec module!(Macro.t()) :: module()
  def module!({:__aliases__, _, parts}) do
    unless Enum.all?(parts, &is_atom/1),
      do: raise(ArgumentError, "use a fully qualified module name")

    Module.concat(parts)
  end

  def module!(_), do: raise(ArgumentError, "use a fully qualified module name")

  @doc """
  Separate public declarations from export denials in a quoted contract.

  Reject a contract that both declares and denies the same name and arity.
  """
  @spec contract(Macro.t()) :: contract()
  def contract(block) do
    {rules, declarations} =
      Enum.split_with(statements(block), &match?({:@, _, [{:deny, _, _}]}, &1))

    deny = Enum.flat_map(rules, &denials!/1)

    for {:@, _, [{kind, _, [entry]}]} <- declarations,
        kind in [:function, :macro, :spec],
        {name, arity} <- declared(entry),
        denied?(deny, name, arity) do
      raise ArgumentError, "#{name}/#{arity} is both declared and denied"
    end

    {normalize({:__block__, [], declarations}), deny}
  end

  defp declared({:when, _, [spec | _]}), do: declared(spec)
  defp declared({:"::", _, [{name, _, args}, _]}) when is_list(args), do: [{name, length(args)}]
  defp declared(entries) when is_list(entries), do: entries
  defp declared(_), do: []

  defp denied?(rules, name, arity), do: {name, arity} in rules or {name, :all} in rules

  defp denials!({:@, _, [{:deny, _, [:hidden]}]}), do: [:hidden]

  defp denials!({:@, _, [{:deny, _, [rules]}]}) when is_list(rules) and rules != [] do
    Enum.map(rules, fn
      {name, arity} = rule when is_atom(name) and (arity == :all or arity in 0..255) -> rule
      _ -> invalid_deny!()
    end)
  end

  defp denials!(_), do: invalid_deny!()

  defp invalid_deny! do
    raise ArgumentError, "expected @deny :hidden or @deny name: arity with 0 to 255 or :all"
  end

  @doc "List denied exports first, followed by changes to the reviewed declarations."
  @spec changes(source(), :internal | contract()) :: [String.t()]
  def changes(source, :internal), do: diff(:internal, read(source))

  def changes(source, {expected, rules}) do
    {actual, violations} = surface(source, rules)
    violations ++ diff(expected, actual)
  end

  @doc """
  Read public declarations from a module or a BEAM file path.

  Return `:internal` for a hidden module and `:missing` if the file is absent.
  Raise if the file lacks the information needed to compare declarations.
  """
  @spec read(source()) :: surface()
  def read(source), do: elem(surface(source, []), 0)

  defp surface(module, rules) when is_atom(module) do
    case :code.where_is_file(~c"#{module}.beam") do
      :non_existing -> {:missing, []}
      path -> surface(List.to_string(path), rules)
    end
  end

  defp surface(path, rules) do
    case Code.fetch_docs(path) do
      {:docs_v1, _, _, _, :hidden, _, _} -> {:internal, []}
      {:docs_v1, _, _, _, _, _, docs} -> declarations(path, docs, rules)
      {:error, :module_not_found} -> {:missing, []}
      _ -> raise ArgumentError, "cannot read docs for #{path}"
    end
  end

  # A child Mix command can compile a newer module than the one loaded in
  # this VM. Read exports, struct fields and callbacks from the same BEAM.
  defp declarations(path, docs, rules) do
    beam = File.read!(path)

    with {:ok, {module, chunks}} <-
           :beam_lib.chunks(beam, [:exports, :debug_info, :abstract_code]),
         {:debug_info_v1, backend, data} <- chunks[:debug_info],
         {:ok, %{struct: struct} = info} <- backend.debug_info(:elixir_v1, module, data, []),
         {:raw_abstract_v1, forms} <- chunks[:abstract_code],
         {:ok, types} <- Typespec.fetch_types(beam),
         {:ok, specs} <- Typespec.fetch_specs(beam),
         {:ok, callbacks} <- Typespec.fetch_callbacks(beam) do
      hidden = hidden_members(docs)
      optional = for {:attribute, _, :optional_callbacks, keys} <- forms, key <- keys, do: key

      # An explicit denial covers even a compiler-generated export.
      generated = generated_exports(struct, callbacks)

      members =
        for {name, arity} = key <- chunks[:exports],
            key not in generated or denied?(rules, name, arity),
            do: member(name, arity)

      {denied, allowed} =
        Enum.split_with(members, fn {_, name, arity} = key ->
          denied?(rules, name, arity) or (:hidden in rules and key in hidden)
        end)

      violations = for {kind, name, arity} <- denied, do: "! denied #{kind} #{name}/#{arity}"

      entries =
        fields(info) ++
          types(types, hidden) ++
          exports(allowed, specs, hidden) ++
          callbacks(optional, callbacks, hidden)

      {normalize(Enum.join(entries, "\n")), violations}
    else
      _ -> raise ArgumentError, "cannot read debug info for #{path}"
    end
  end

  @doc "Report missing modules, visibility changes, removals and additions in a contract comparison."
  @spec diff(:internal | declarations(), surface()) :: [String.t()]
  def diff(:internal, :internal), do: []
  def diff(_, :missing), do: ["module is missing"]
  def diff(:internal, _), do: ["expected an internal module, found a public module"]
  def diff(_, :internal), do: ["expected a public module, found an internal module"]

  def diff(expected, actual) do
    removed = for item <- expected -- actual, do: "- " <> item
    added = for item <- actual -- expected, do: "+ " <> item
    removed ++ added
  end

  @doc "Sort declarations and union members so source order and location do not affect comparison."
  @spec normalize(Macro.t() | String.t()) :: declarations()
  def normalize(nil), do: []
  def normalize(""), do: []
  def normalize(source) when is_binary(source), do: normalize(Code.string_to_quoted!(source))

  def normalize(block) do
    block
    |> statements()
    |> Enum.map(fn item -> item |> Macro.postwalk(&canonical/1) |> Macro.to_string() end)
    |> Enum.sort()
  end

  defp statements(nil), do: []
  defp statements({:__block__, _, entries}), do: entries
  defp statements(entry), do: [entry]

  defp canonical({:|, _, [left, right]}) do
    (alternatives(left) ++ alternatives(right))
    |> Enum.sort_by(&Macro.to_string/1, :desc)
    |> Enum.reduce(fn item, union -> {:|, [], [item, union]} end)
  end

  # Older compilers expand an omitted exception marker to true. Elixir 1.20
  # uses term(). Only the compiler-owned marker inside a struct differs.
  if Version.match?(System.version(), "< 1.20.0") do
    defp canonical({:%, _, [name, {:%{}, _, fields}]}) do
      fields =
        Enum.map(fields, fn
          {:__exception__, true} -> {:__exception__, {:term, [], []}}
          field -> field
        end)

      {:%, [], [name, {:%{}, [], fields}]}
    end
  end

  defp canonical(node), do: Macro.update_meta(node, fn _ -> [] end)

  defp alternatives({:|, _, [left, right]}), do: alternatives(left) ++ alternatives(right)
  defp alternatives(item), do: [item]

  defp hidden_members(docs) do
    for {{kind, name, arity}, _, _, :hidden, meta} <- docs,
        n <- (arity - Map.get(meta, :defaults, 0))..arity,
        into: MapSet.new(),
        do: {kind, name, n}
  end

  defp fields(%{struct: nil}), do: []

  defp fields(%{struct: keys} = info) do
    required = required_keys(info)

    fields =
      for key <- keys, do: {key.field, if(key.field in required, do: :required, else: :optional)}

    ["@struct " <> inspect(Enum.sort(fields), limit: :infinity)]
  end

  defp required_keys(%{struct: []}), do: []

  defp required_keys(%{struct: [%{required: _} | _] = keys}),
    do: for(key <- keys, key.required, do: key.field)

  # Elixir 1.18 stores enforced keys in the initial accumulator of the
  # generated __struct__/1. Inspect its AST without loading consumer code.
  defp required_keys(%{definitions: definitions}) do
    {_, _, _, [{_, _, _, body}]} = List.keyfind(definitions, {:__struct__, 1}, 0)

    Enum.find_value(Macro.prewalker(body), fn
      {{:., _, [Enum, :reduce]}, _, [_, {{:%{}, _, _}, keys}, _]} when is_list(keys) -> keys
      {{:., _, [Enum, :reduce]}, _, [_, {:%{}, _, _}, _]} -> []
      _ -> nil
    end) || raise ArgumentError, "cannot determine enforced struct keys"
  end

  defp types(types, hidden) do
    for {kind, {name, _, args} = type} <- types,
        kind in [:type, :opaque],
        {:type, name, length(args)} not in hidden do
      case kind do
        :opaque -> "@opaque #{name}: #{length(args)}"
        :type -> "@type " <> render(Typespec.type_to_quoted(type))
      end
    end
    |> Enum.sort()
  end

  defp generated_exports(struct, callbacks) do
    [__info__: 1, module_info: 0, module_info: 1] ++
      if(struct, do: [__struct__: 0, __struct__: 1], else: []) ++
      if(callbacks != [], do: [behaviour_info: 1], else: [])
  end

  defp exports(members, specs, hidden) do
    signatures = signatures(specs)

    for {kind, name, arity} = key <- members,
        key not in hidden do
      case Map.get(signatures, {kind, name, arity}) do
        nil -> ["@#{kind} #{name}: #{arity}"]
        entries -> Enum.sort(Enum.map(entries, &declaration(kind, &1)))
      end
    end
    |> List.flatten()
  end

  defp callbacks(optional, callbacks, hidden) do
    for {{name, arity} = key, entries} <- Enum.sort(callbacks),
        {kind, callback, n} = member(name, arity),
        tag = if(kind == :macro, do: :macrocallback, else: :callback),
        {tag, callback, n} not in hidden do
      specs = for entry <- entries, do: declaration(tag, Typespec.spec_to_quoted(name, entry))
      flags = if key in optional, do: ["@optional_callbacks #{callback}: #{n}"], else: []
      Enum.sort(specs) ++ flags
    end
    |> List.flatten()
  end

  defp signatures(specs) do
    Map.new(specs, fn {{name, arity}, entries} ->
      {member(name, arity), Enum.map(entries, &Typespec.spec_to_quoted(name, &1))}
    end)
  end

  defp member(name, arity) do
    case Atom.to_string(name) do
      "MACRO-" <> macro -> {:macro, String.to_existing_atom(macro), arity - 1}
      _ -> {:function, name, arity}
    end
  end

  defp declaration(:function, spec), do: "@spec " <> render(spec)
  defp declaration(:callback, spec), do: "@callback " <> render(spec)

  defp declaration(kind, spec), do: "@#{kind} " <> render(drop_caller(spec))

  defp render(ast) do
    ast
    |> Macro.prewalk(&Macro.update_meta(&1, fn _ -> [] end))
    |> Macro.to_string()
  end

  # The BEAM adds a caller argument to macros and macro callbacks.
  defp drop_caller({:when, meta, [spec, constraints]}),
    do: {:when, meta, [drop_caller(spec), constraints]}

  defp drop_caller({:"::", meta, [{name, location, [_caller | args]}, result]}) do
    {:macro, original, _} = member(name, length(args) + 1)
    {:"::", meta, [{original, location, args}, result]}
  end
end
