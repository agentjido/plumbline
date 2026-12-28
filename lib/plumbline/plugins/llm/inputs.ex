defmodule Plumbline.Plugins.LLM.Inputs do
  @moduledoc false
  alias Plumbline.Plugins.LLM.{Specs, Workspace}

  @fields ~w(writer verify local_providers)
  @spec project!(String.t()) :: {map(), map(), map()}
  def project!(name) do
    files = Workspace.source(".")
    standard = Plumbline.Config.load!()
    spec = Specs.load!(name, standard)
    policy = load!(name, files)
    all = if policy.verify == [], do: files, else: Workspace.source(".", policy.verify)

    unless Map.take(all, Map.keys(files)) == files,
      do: raise(ArgumentError, "Changed project inputs")

    {standard, Map.put(spec, :policy, policy), all}
  end

  defp load!(name, files) do
    path = "test/plumbline/specs/#{name}.json"

    case Map.fetch(files, path) do
      :error ->
        %{writer: nil, verify: [], local_providers: []}

      {:ok, digest} ->
        json = File.read!(path)
        unless Specs.sha(json) == digest, do: raise(ArgumentError, "Changed input #{path}")
        parse!(JSON.decode!(json), files)
    end
  end

  defp parse!(data, files) do
    unless is_map(data) and Map.keys(data) -- @fields == [] and
             Enum.all?(data, fn {_, list} -> strings?(list) end),
           do:
             raise(ArgumentError, "Expected unique path or module lists for #{inspect(@fields)}")

    writer = data["writer"]
    verify = Map.get(data, "verify", [])

    if writer, do: validate_writer!(writer, files)

    for root <- verify do
      unless Regex.match?(~r/\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/, root) and
               String.downcase(root) not in ~w(deps tmp cover doc),
             do: raise(ArgumentError, "Expected a top-level verifier input, got #{inspect(root)}")
    end

    %{writer: writer, verify: verify, local_providers: Map.get(data, "local_providers", [])}
  end

  defp validate_writer!(writer, files) do
    unless Enum.any?(writer, &Workspace.editable?/1) and
             Enum.all?(writer, &(Map.has_key?(files, &1) and source?(&1))),
           do: raise(ArgumentError, "Expected existing writer files and at least one lib/*.ex")
  end

  defp strings?(list),
    do:
      is_list(list) and Enum.uniq(list) == list and Enum.all?(list, &(is_binary(&1) and &1 != ""))

  defp source?("test/support/" <> path), do: Workspace.editable?("lib/" <> path)
  defp source?(path), do: Workspace.editable?(path)

  @spec editable?(map(), String.t()) :: boolean()
  def editable?(inputs, path),
    do: Workspace.editable?(path) and (is_nil(inputs.writer) or path in inputs.writer)
end
