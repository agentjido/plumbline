defmodule Mix.Tasks.Plumbline do
  use Mix.Task
  alias Mix.Tasks.Plumbline.Step
  alias Plumbline.Catalog
  alias Plumbline.Report
  alias Plumbline.Standards
  alias Plumbline.Terminal

  @shortdoc "Assess the current project and report quality gaps"
  @moduledoc """
  Run all enabled checks in the current folder. Use mix plumbline.ci to enforce the result.
  Use --report to read the last matching assessment without running checks.
  """

  @version Mix.Project.config()[:version]

  @impl true
  @spec run([String.t()]) :: :ok
  def run([]), do: Terminal.run()
  def run(["--verbose"]), do: human(Plumbline.Runner.run())
  def run(["--agent"]), do: agent(quiet_assessment())
  def run(["--report"]), do: human(Plumbline.Runner.report())
  def run(["--report", "--agent"]), do: agent(Plumbline.Runner.report())
  def run(["--agent", "--report"]), do: run(["--report", "--agent"])
  def run(["--only", name]), do: Step.selected(name, false)
  def run(["--only", name, "--agent"]), do: Step.selected(name, true)
  def run(["--agent", "--only", name]), do: run(["--only", name, "--agent"])

  def run(["--help"]),
    do:
      IO.puts(
        @moduledoc <>
          """

          mix plumbline [--agent]                Run a fresh assessment
          mix plumbline --verbose                Show tool output and settings
          mix plumbline --report [--agent]       Read local evidence
          mix plumbline --only STEP [--agent]    Run a focused check
          mix plumbline.behavior                 Run named scenarios with ExUnit
          mix plumbline.init                     Prepare a maintainer interview
          mix plumbline.ci                       Fail on required findings
          mix plumbline.challenge [GROUP ...]    Find changes the proofs miss
          mix plumbline.climb [--agent]          List repairs from local evidence
          mix plumbline.lock                     Preview the project lock
          mix plumbline.lock --write             Write the project lock for review

          Built-in steps: #{Enum.join(Catalog.steps(), " ")}
          For a configured project plugin, use its module name.
          """
      )

  def run(_),
    do: Mix.raise("Usage: mix plumbline [--verbose | [--report | --only STEP] [--agent]]")

  defp quiet_assessment do
    parent = Process.group_leader()
    {:ok, sink} = StringIO.open("")

    try do
      Process.group_leader(self(), sink)
      Plumbline.Runner.run()
    after
      Process.group_leader(self(), parent)
      StringIO.close(sink)
    end
  end

  defp human(report) do
    project = Mix.Project.config()
    aliases = project[:aliases] || []
    deps = Enum.map(project[:deps] || [], &elem(&1, 0))
    package = project[:app] || "umbrella"

    lines = [
      "#{package} #{project[:version]} · Plumbline #{@version} · #{Mix.env()}",
      summary(report),
      "Adoption   #{adoption(package, deps)}",
      "CI refs    #{references(aliases)}",
      "Detected   #{summarize(Catalog.detected(project, deps))}",
      "Checks and settings",
      Enum.map(report.plan, &Report.describe(&1, report))
    ]

    lines |> List.flatten() |> Enum.join("\n") |> Mix.shell().info()
  end

  defp agent(report), do: IO.puts(JSON.encode!(Report.agent(report)))

  defp summary(report) do
    rows =
      for {id, title, problems} <- report.standards do
        "  #{String.pad_trailing(title, 13)} #{result(id, problems, report)}"
      end

    [
      "CI         #{Report.verdict(report)} · #{policy(report)}",
      Report.levels(report),
      issues("Failed", report.failures),
      issues("Advisory", report.advisories),
      api_summary(report.api),
      behavior_summary(report.behavior),
      Report.scenarios(report.observations["obligations"]),
      Report.available(report),
      "Next       #{report.next}",
      rows,
      for(
        row <- report.practices,
        row.status != :off,
        do: "  #{String.pad_trailing(row.title, 24)} #{row.status} · #{row.run}"
      )
    ]
  end

  defp policy(%{protected: nil}), do: "no lock · all enabled checks required"

  defp policy(report), do: "#{Report.protection(report)} required"

  defp api_summary(%{status: :none}),
    do: "API tests  0 · none · mix plumbline.api.generate MyModule"

  defp api_summary(api) do
    hint =
      cond do
        api.status == :changed -> "restore the approved files or request review"
        api.result == :failed -> "mix test test/plumbline"
        true -> "test/plumbline"
      end

    "API tests  #{api.count} · #{api.status} · #{api.result} · #{hint}"
  end

  defp behavior_summary(%{status: :none}), do: []

  defp behavior_summary(behavior) do
    unit = if behavior.count == 1, do: "file", else: "files"
    "Behavior   #{behavior.count} #{unit} · #{behavior.status} · #{behavior.result}"
  end

  defp issues(_, []), do: []
  defp issues(label, checks), do: String.pad_trailing(label, 11) <> Enum.join(checks, ", ")

  defp result(_, :unknown, _), do: "unverified"

  defp result(id, [], report) do
    if Standards.covers?(report.measured, id) do
      "met"
    else
      {_, title, _} = Enum.find(report.standards, fn {_, _, issues} -> issues != [] end)
      "checks passed · reach #{title} first"
    end
  end

  defp result(id, _, report), do: Map.fetch!(report.summaries, id)

  defp adoption(:plumbline, _), do: "self"

  defp adoption(_, deps) do
    if :plumbline in deps, do: "direct dependency", else: "no direct dependency"
  end

  defp references(aliases) do
    names =
      for {name, commands} <- aliases, "plumbline.ci" in List.wrap(commands), do: to_string(name)

    tasks = Enum.map_join(["plumbline.ci" | names], "|", &Regex.escape/1)
    pattern = ~r/^[^#\n]*\bmix\h+(?:#{tasks})(?=$|[\s#;&|"'])/m

    workflows =
      for file <- Path.wildcard(".github/workflows/*.{yml,yaml}"),
          {:ok, body} <- [File.read(file)],
          Regex.match?(pattern, body),
          do: file

    summarize(Enum.map(names, &"mix #{&1} alias") ++ workflows)
  end

  defp summarize([]), do: "none found"
  defp summarize(items), do: Enum.join(items, ", ")
end
