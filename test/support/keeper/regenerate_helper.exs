# Run explicitly from the workspace with Keeper's compiled dependencies.
# elixir -pa 'keeper/_build/prod/lib/*/ebin' plumbline/test/support/keeper/regenerate_helper.exs \
#   PLUMBLINE_YAML BEFORE_JSON AFTER_JSON JIDO_YAML JIDO_JSON
# Inspect the output before replacing replay_helper.exs. Never run this during tests.
[plumbline, before, repaired, jido, snapshot] = System.argv()

read = fn name, project, config, file ->
  facts = file |> File.read!() |> JSON.decode!()
  subject = Keeper.load!(config, facts)
  {ci, rows} = Keeper.ci(subject)
  46 = length(rows)

  # Only these historical scalar values may leave the source snapshots.
  allowed = ~w(read write success type_checked first_time_contributors all_external_contributors)
  prefix = project <> "."

  entries =
    for row <- rows do
      true = String.starts_with?(row.id, prefix)
      key = String.replace_prefix(row.id, prefix, "")
      true = Map.fetch!(facts, key) === row.actual
      true = row.actual in ([nil, true, false, 0, 3, 96.53] ++ allowed)
      {key, Map.delete(row, :id)}
    end

  %{
    name: name,
    project: project,
    rows: entries,
    ci: ci,
    climb: Enum.map(Keeper.climb(subject, 46), & &1.id)
  }
end

baseline = read.("after", "plumbline", plumbline, repaired)

profiles = [
  read.("before", "plumbline", plumbline, before),
  baseline,
  read.("jido", "jido", jido, snapshot)
]

diff = fn entry, base -> Map.reject(entry, fn {k, v} -> Map.fetch(base, k) === {:ok, v} end) end
{_, defaults} = hd(baseline.rows)
checks = for {key, row} <- baseline.rows, do: {key, diff.(row, defaults)}

cases =
  for profile <- profiles do
    true = Enum.map(profile.rows, &elem(&1, 0)) == Enum.map(baseline.rows, &elem(&1, 0))

    overrides =
      for {{key, row}, {key, reference}} <- Enum.zip(profile.rows, baseline.rows),
          row !== reference,
          into: %{},
          do: {key, diff.(row, reference)}

    %{profile | rows: overrides}
  end

literal = fn term -> inspect(term, limit: :infinity, printable_limit: :infinity) end

"""
# Generated offline by regenerate_helper.exs with Keeper 8589e5a.
# The repaired snapshot supplies common values. Each profile stores only changes.
defmodule Support.Keeper.ReplayHelper do
  @moduledoc false
  @defaults #{literal.(defaults)}
  @checks #{literal.(checks)}
  @cases #{literal.(cases)}

  def cases do
    for profile <- @cases do
      entries =
        for {key, fields} <- @checks do
          row =
            @defaults
            |> Map.merge(fields)
            |> Map.merge(Map.get(profile.rows, key, %{}))
            |> Map.put(:id, profile.project <> "." <> key)

          {key, row}
        end

      facts = Map.new(entries, fn {key, row} -> {key, row.actual} end)
      Map.put(%{profile | rows: Enum.map(entries, &elem(&1, 1))}, :facts, facts)
    end
  end
end
"""
|> Code.format_string!()
|> IO.puts()
