defmodule Plumbline.Plugins.LLM.Specs do
  @moduledoc false
  alias Plumbline.Plugins.Behavior
  alias Plumbline.Plugins.LLM.Workspace
  alias Plumbline.Prompt
  @root "test/plumbline"
  @budget 100_000

  @spec sha(iodata()) :: String.t()
  def sha(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  @spec load!(String.t() | nil, map()) :: map()
  def load!(name, standard) do
    unless is_binary(name) and Regex.match?(~r/\A[a-zA-Z][a-zA-Z0-9_-]*\z/, name),
      do: raise(ArgumentError, "Expected --spec NAME")

    spec = "#{@root}/specs/#{name}.md"
    feature = "#{@root}/features/#{name}.feature"
    digest = sha(File.read!(spec))
    binding = "# plumbline-spec-sha256: " <> digest

    unless Enum.filter(
             File.stream!(feature) |> Stream.map(&String.trim/1),
             &String.starts_with?(&1, "# plumbline-spec-sha256:")
           ) == [binding],
           do: raise(ArgumentError, "Missing or stale spec binding. Expected #{binding}")

    checks = required!(standard, feature)

    paths = [
      spec,
      feature,
      "AGENTS.md",
      "#{@root}/specs/architecture.md",
      "guidance/dependencies.md"
    ]

    inputs =
      for path <- paths, File.regular?(path), do: %{path: path, sha256: sha(File.read!(path))}

    scenarios =
      for {c, i} <- Enum.with_index(checks, 1), into: %{} do
        dir = "#{@root}/contracts/#{name}"
        base = Path.join(dir, String.pad_leading(to_string(i), 2, "0"))
        title = Behavior.slug(c.metadata.selection.tags["scenario"])
        named = Path.join(dir, "scenario_#{title}_test.exs")
        pending = base <> ".exs"
        paths = [pending, base <> "_test.exs", named]

        case Enum.filter(paths, &File.regular?/1) do
          [file] ->
            {c.id,
             %{
               file: file,
               active: if(file == pending, do: base <> "_test.exs", else: file),
               selection: c.metadata.selection,
               sha256: sha(File.read!(file))
             }}

          _ ->
            raise ArgumentError, "Expected one reviewed file for #{base} or #{named}"
        end
      end

    %{name: name, digest: digest, inputs: inputs, scenarios: scenarios}
  end

  defp required!(standard, feature) do
    checks =
      for c <- standard.checks,
          not Plumbline.Result.review?(c),
          get_in(c.metadata, [:selection, :feature]) == feature,
          do: c

    titles = Enum.map(Behavior.checks(features: [feature]), & &1.metadata.selection.tags)

    unless checks != [] and Enum.map(checks, & &1.metadata.selection.tags) == titles and
             Enum.uniq(titles) == titles,
           do: raise(ArgumentError, "Expected unique required scenarios in feature order")

    checks
  end

  defp read!(%{path: path, sha256: hash}) do
    content = File.read!(path)
    if sha(content) != hash, do: raise(ArgumentError, "Stale guidance #{path}")
    content
  end

  @spec prompt(map(), map(), list()) :: map() | nil
  def prompt(spec, base, feedback) do
    target = List.first(base.gaps)
    item = spec.scenarios[target]

    if item do
      blocks = for input <- spec.inputs, do: "--- #{input.path} ---\n" <> read!(input)
      verify = ["mix", "test", item.active]
      writer = get_in(spec, [:policy, :writer])

      allowed =
        if writer,
          do: Enum.filter(writer, &Workspace.editable?/1),
          else: ["lib/**/*.ex"]

      text =
        Enum.join(
          [
            Prompt.writer(),
            "Only propose changes to " <> Enum.join(allowed, ", "),
            "Spec #{@root}/specs/#{spec.name}.md",
            "Scenario " <> item.selection.tags["scenario"],
            Enum.join(item.selection.steps, "\n"),
            "Reviewed test " <> item.file,
            "Host verification " <> Enum.join(verify, " "),
            "Previous passes " <> JSON.encode!(base.met),
            "Feedback " <> JSON.encode!(feedback),
            Enum.join(blocks, "\n")
          ],
          "\n"
        )

      if byte_size(text) > @budget, do: raise(ArgumentError, "Guidance exceeds prompt budget")

      %{
        prompt: text,
        prompt_sha256: sha(text),
        guidance: spec.inputs,
        spec_sha256: spec.digest,
        provider: "codex",
        target: target,
        writer: writer,
        allowed: allowed,
        verify: verify,
        feedback: feedback,
        budget_bytes: @budget
      }
    end
  end
end
