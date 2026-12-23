defmodule Plumbline.Plugins.Mix.Dependencies do
  @moduledoc false
  @behaviour Plumbline.Plugin

  alias Plumbline.Check
  alias Plumbline.Plugins.Findings

  @impl true
  def check, do: Check.new!(:required, "dependencies", max: 0)

  @impl true
  def options!(opts) do
    apps = Keyword.validate!(opts, [:forbid])[:forbid]

    unless match?([_ | _], apps) and
             Enum.all?(apps, &(is_atom(&1) and &1 not in [nil, true, false])),
           do:
             raise(
               ArgumentError,
               "dependencies expects forbid: [app, ...] with application atoms"
             )

    [forbid: Enum.uniq(apps)]
  end

  @impl true
  def observe(keys, opts) do
    deps = Mix.Project.config()[:deps] || []
    apps = Keyword.fetch!(opts, :forbid)

    Findings.collect(keys, "mix.exs", fn _ ->
      for app <- apps,
          List.keymember?(deps, app, 0),
          do: "Remove the forbidden direct dependency #{inspect(app)} from mix.exs."
    end)
  end
end
