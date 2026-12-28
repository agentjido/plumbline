defmodule Plumbline.Plugins.Mutation.Counterexample do
  @moduledoc false
  alias Plumbline.Plugins.LLM.{Inputs, Specs, Trials, Verification, Workspace}

  @spec run!(String.t(), Path.t()) :: map()
  def run!(name, path) do
    {_, spec, files} = Inputs.project!(name)
    {scenario, file, original, changed} = replacement!(File.read!(path) |> JSON.decode!(), files)
    item = reviewed!(spec, scenario)

    result =
      Trials.temporary(fn tmp ->
        dir = Path.join(tmp, "project")
        Workspace.copy(".", dir, files)

        if item.file != item.active,
          do: File.rename!(Path.join(dir, item.file), Path.join(dir, item.active))

        baseline = Workspace.manifest(dir)
        expected = original!(dir, baseline, item)
        File.write!(Path.join(dir, file), changed)
        mutated = Map.put(baseline, file, Specs.sha(changed))
        run = Verification.focused(dir, mutated, item, nil)
        File.write!(Path.join(dir, file), original)

        unless original!(dir, baseline, item) == expected,
          do: raise(ArgumentError, "The original test cases changed")

        verdict!(expected, run, item.selection.tags)
      end)

    unless Workspace.source(".", spec.policy.verify) == files,
      do: raise(ArgumentError, "Project inputs changed during the counterexample")

    {status, line} = result

    %{
      status: status,
      assertion_line: line,
      spec: name,
      scenario: scenario,
      file: file,
      test: item.file,
      spec_sha256: spec.digest,
      test_sha256: item.sha256,
      source_sha256: Specs.sha(original),
      changed_sha256: Specs.sha(changed),
      verified_original: true
    }
  end

  defp reviewed!(spec, scenario) do
    case for({_, item} <- spec.scenarios, item.selection.tags["scenario"] == scenario, do: item) do
      [item] -> item
      _ -> raise ArgumentError, "Expected one reviewed scenario for #{inspect(scenario)}"
    end
  end

  defp replacement!(
         %{"scenario" => scenario, "file" => file, "before" => from, "after" => to} = data,
         files
       )
       when map_size(data) == 4 and is_binary(from) and from != "" and is_binary(to) and
              from != to do
    unless Workspace.editable?(file) and Map.has_key?(files, file),
      do: raise(ArgumentError, "Expected an existing lib/**/*.ex file")

    original = File.read!(file)

    case :binary.matches(original, from) do
      [_] -> {scenario, file, original, String.replace(original, from, to, global: false)}
      _ -> raise ArgumentError, "Expected exactly one match for the counterexample"
    end
  end

  defp replacement!(_, _),
    do: raise(ArgumentError, "Expected scenario, file and distinct before and after strings")

  defp original!(dir, files, item) do
    case Verification.focused(dir, files, item, nil) do
      %{exit: 0, cases: cases} -> identities(cases)
      _ -> raise ArgumentError, "The original scenario must pass before and after the change"
    end
  end

  defp identities(cases), do: Enum.map(cases, &Map.drop(&1, ~w(outcome time_us)))

  defp verdict!(expected, %{cases: cases, exit: exit, errors: errors}, tags) do
    unless identities(cases) == expected, do: raise(ArgumentError, "The selected cases changed")

    case Enum.filter(cases, &(&1["outcome"] == "failed")) do
      [] when exit == 0 ->
        {:survived, nil}

      [row] ->
        if Map.take(row["tags"], ~w(feature scenario)) == tags,
          do: {:detected, hd(errors)["line"]},
          else: raise(ArgumentError, "An unrelated assertion failed")

      _ ->
        raise ArgumentError, "Expected only the selected scenario to fail"
    end
  end

  defp verdict!(_, _, _),
    do: raise(ArgumentError, "Missing assertion evidence for the counterexample")
end
