defmodule Plumbline.API do
  @moduledoc """
  Read the public declarations of a compiled Elixir module. A spec implies the
  export at that arity. An export without its own spec keeps its name and arity.
  """

  alias Code.Typespec

  @type contracts :: %{
          optional(:result) => :unverified | :passed | :failed,
          count: non_neg_integer(),
          digest: String.t() | nil,
          status: :none | :unprotected | :protected | :changed
        }

  @doc "Compare the names and contents of API tests with the accepted digest."
  @spec contracts(String.t() | nil, [{Path.t(), String.t()}]) :: contracts()
  def contracts(accepted, files \\ files()) do
    digest =
      if files != [], do: :crypto.hash(:sha256, :erlang.term_to_binary(files)) |> Base.encode16()

    status =
      cond do
        is_nil(accepted) and is_nil(digest) -> :none
        is_nil(accepted) -> :unprotected
        accepted == digest -> :protected
        true -> :changed
      end

    %{count: length(files), digest: digest, status: status}
  end

  @doc "Select the same contract files for the CI check and the lock."
  @spec files() :: [{Path.t(), String.t()}]
  def files do
    {files, _errors} = discover()
    files
  end

  @doc "Keep invalid candidates in the plan and digest so a parse error cannot disable the check."
  @spec discover() :: {[{Path.t(), String.t()}], [String.t()]}
  def discover do
    for path <- Path.wildcard("test/plumbline/**/*_test.exs") |> Enum.sort(:desc),
        body = File.read!(path),
        String.contains?(body, "Plumbline.APICase"),
        reduce: {[], []} do
      acc -> collect(path, body, acc)
    end
  end

  defp collect(path, body, {files, errors} = acc) do
    case Code.string_to_quoted(body) do
      {:ok, ast} ->
        if contract?(ast), do: {[{path, body} | files], errors}, else: acc

      {:error, {location, reason, _}} ->
        message = if is_tuple(reason), do: elem(reason, 0), else: reason
        issue = "#{path}:#{location[:line]} invalid API contract: #{message}"
        {[{path, body} | files], [issue | errors]}
    end
  end

  defp contract?(ast) do
    Enum.any?(Macro.prewalker(ast), fn
      {:use, _, [{:__aliases__, _, parts} | _]} ->
        parts in [[:Plumbline, :APICase], [:"Elixir", :Plumbline, :APICase]]

      _ ->
        false
    end)
  end

  @doc "Return the declarations for a public_api block, in deterministic order."
  @spec declarations(module()) :: [String.t()]
  def declarations(module) do
    with {:module, ^module} <- Code.ensure_loaded(module),
         {:docs_v1, _, _, _, doc, _, docs} when doc != :hidden <- Code.fetch_docs(module),
         {:ok, types} <- Typespec.fetch_types(module),
         {:ok, specs} <- Typespec.fetch_specs(module),
         {:ok, callbacks} <- Typespec.fetch_callbacks(module) do
      hidden = hidden_members(docs)

      fields(module) ++
        types(types, hidden) ++
        exports(module, specs, hidden) ++
        callbacks(module, callbacks, hidden)
    else
      _ ->
        raise ArgumentError,
              "Cannot read public API for #{inspect(module)}. Compile a public module with docs and debug info."
    end
  end

  defp hidden_members(docs) do
    for {{kind, name, arity}, _, _, :hidden, meta} <- docs,
        n <- (arity - Map.get(meta, :defaults, 0))..arity,
        into: MapSet.new(),
        do: {kind, name, n}
  end

  defp fields(module) do
    case module.__info__(:struct) do
      nil ->
        []

      keys ->
        fields =
          for key <- keys, do: {key.field, if(key.required, do: :required, else: :optional)}

        ["@struct " <> inspect(Enum.sort(fields), limit: :infinity)]
    end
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

  defp exports(module, specs, hidden) do
    signatures = signatures(specs)

    for kind <- [:function, :macro],
        {name, arity} <- members(module, kind),
        {kind, name, arity} not in hidden do
      case Map.get(signatures, {kind, name, arity}) do
        nil -> ["@#{kind} #{name}: #{arity}"]
        entries -> Enum.sort(Enum.map(entries, &declaration(kind, &1)))
      end
    end
    |> List.flatten()
  end

  defp members(module, :function),
    do: module.__info__(:functions) -- [__struct__: 0, __struct__: 1]

  defp members(module, :macro), do: module.__info__(:macros)

  defp callbacks(_module, [], _hidden), do: []

  defp callbacks(module, callbacks, hidden) do
    optional = module.behaviour_info(:optional_callbacks)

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

  defp declaration(kind, spec) do
    "@#{kind} " <> render(drop_caller(spec))
  end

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
