defmodule Plumbline.Plugins.PublicAPI do
  @moduledoc "Compare compiled project modules with the declarations in Plumbline.APICase tests."
  @behaviour Plumbline.Plugin

  alias Plumbline.{API, Check, Plugin}
  alias Plumbline.Plugins.Findings

  @impl true
  def check do
    for fact <- ~w(public_api.changed public_api.missing),
        do: Check.new!(:required, fact, max: 0, requires: ["compile"])
  end

  @impl true
  def recommend(%{error: error}) when is_binary(error), do: "Check the API contract. #{error}"

  def recommend(%{fact: "public_api.missing", evidence: %{findings: [module | _]}}),
    do: "Add a public_api contract for #{module}."

  def recommend(%{fact: "public_api.changed", evidence: %{findings: [first | _]}}) do
    if String.contains?(first, " ! denied "),
      do: "Remove the export or make it private. #{first}",
      else: "Review the change against the API contract. #{first}"
  end

  def recommend(_), do: nil

  @impl true
  def options!(opts) do
    opts = Keyword.validate!(opts, modules: :all)
    modules = opts[:modules]

    unless modules == :all or
             (is_list(modules) and modules != [] and Enum.all?(modules, &is_atom/1)),
           do: raise(ArgumentError, "expected a nonempty list of modules")

    opts
  end

  @impl true
  def observe(keys, opts) do
    contracts = contracts()

    # Explicit module selections also work in a standalone ExUnit VM.
    directory =
      if List.keymember?(Application.started_applications(), :mix, 0) &&
           Mix.Project.config()[:app],
         do: Mix.Project.compile_path()

    scope = Keyword.get(opts, :modules, :all)

    findings =
      scope
      |> modules!(directory, contracts)
      |> Enum.uniq()
      |> Enum.flat_map(fn module ->
        path = directory && Path.join(directory, "#{module}.beam")
        source = if scope == :all || (path && File.regular?(path)), do: path, else: module
        compare(module, source, contracts[module])
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Findings.collect(keys, "Plumbline.APICase", &Map.get(findings, &1, []))
  rescue
    e in [ArgumentError, File.Error, SyntaxError, TokenMissingError, MismatchedDelimiterError] ->
      Plugin.result(keys, {:error, Exception.message(e)})
  end

  defp modules!(:all, nil, _),
    do: raise(ArgumentError, "select modules or run the public API check in a Mix project")

  defp modules!(:all, directory, contracts) do
    beams = Path.wildcard(Path.join(directory, "Elixir.*.beam"))

    if beams == [],
      do: raise(ArgumentError, "compile the project before checking its public API")

    Enum.map(beams, &String.to_atom(Path.basename(&1, ".beam"))) ++ Map.keys(contracts)
  end

  defp modules!(selected, _, _), do: selected

  defp compare(module, source, nil) do
    if API.read(source) == :internal, do: [], else: [{"public_api.missing", inspect(module)}]
  end

  defp compare(module, source, expected) do
    for line <- API.changes(source, expected),
        do: {"public_api.changed", "#{inspect(module)} #{line}"}
  end

  @doc false
  @spec contracts() :: %{module() => :internal | {[String.t()], list()}}
  def contracts, do: Enum.reduce(Path.wildcard("test/**/*_test.exs"), %{}, &read_contracts/2)

  # Read only direct declarations. Do not evaluate test setup or test bodies.
  defp read_contracts(file, acc) do
    source = File.read!(file)

    if String.contains?(source, "Plumbline.APICase") do
      for {:defmodule, _, [_, [do: body]]} <-
            statements(Code.string_to_quoted!(source, file: file)),
          entries = statements(body),
          Enum.any?(
            entries,
            &match?({:use, _, [{:__aliases__, _, [:Plumbline, :APICase]} | _]}, &1)
          ),
          {kind, meta, args} when kind in [:public_api, :internal] <- entries,
          reduce: acc do
        contracts -> put_contract!(contracts, kind, args, file, meta[:line])
      end
    else
      acc
    end
  end

  defp put_contract!(contracts, kind, args, file, line) do
    {module, expected} =
      case {kind, args} do
        {:internal, [target]} -> {API.module!(target), :internal}
        {:public_api, [target, [do: block]]} -> {API.module!(target), API.contract(block)}
        _ -> raise ArgumentError, "invalid #{kind} declaration"
      end

    if Map.has_key?(contracts, module),
      do: raise(ArgumentError, "duplicate Plumbline API contract for #{inspect(module)}")

    Map.put(contracts, module, expected)
  rescue
    e in ArgumentError ->
      reraise ArgumentError, [message: "#{file}:#{line}: #{Exception.message(e)}"], __STACKTRACE__
  end

  defp statements({:__block__, _, entries}), do: entries
  defp statements(entry), do: [entry]
end
