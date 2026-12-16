defmodule Mix.Tasks.Plumbline do
  use Mix.Task
  alias Mix.Tasks.Plumbline.Step
  alias Plumbline.Catalog
  alias Plumbline.Climb
  alias Plumbline.Plan
  alias Plumbline.Report
  alias Plumbline.Standards

  @shortdoc "Assess the current project and report quality gaps"
  @moduledoc """
  Run all enabled checks in the current folder. Use mix plumbline.ci to enforce the result.
  Use --report to read the last matching assessment without running checks.
  """

  @version Mix.Project.config()[:version]

  @impl true
  @spec run([String.t()]) :: :ok
  def run([]), do: human(Plumbline.ci())
  def run(["--agent"]), do: agent(quiet_assessment())
  def run(["--report"]), do: human(Plumbline.report())
  def run(["--report", "--agent"]), do: agent(Plumbline.report())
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
          mix plumbline --report [--agent]       Read local evidence
          mix plumbline --only STEP [--agent]    Run a focused check
          mix plumbline.ci                       Fail on required findings
          mix plumbline.climb                    List repairs from local evidence

          Steps: #{Enum.join(Catalog.steps(), " ")}
          """
      )

  def run(_), do: Mix.raise("Usage: mix plumbline [--report | --only STEP] [--agent]")

  defp quiet_assessment do
    parent = Process.group_leader()
    {:ok, sink} = StringIO.open("")

    try do
      Process.group_leader(self(), sink)
      Plumbline.ci()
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
      Enum.map(report.plan, &describe(&1, report))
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
      "CI         #{verdict(report)} · #{policy(report)}",
      "Protected  #{Climb.protected(report)}",
      "Measured   #{Climb.measured(report)}",
      failure_summary(report.failures),
      advisory_summary(report.advisories),
      api_summary(report.api),
      Climb.available(report),
      "Next       #{report.next}",
      rows,
      for(
        row <- report.practices,
        row.status != :off,
        do: "  #{String.pad_trailing(row.title, 24)} #{row.status} · #{row.run}"
      )
    ]
  end

  defp verdict(%{failures: [_ | _]}), do: "FAIL"
  defp verdict(%{state: :measured}), do: "PASS"
  defp verdict(_), do: "unverified"

  defp policy(%{protected: nil}), do: "no lock · all enabled checks required"

  defp policy(%{protected: through, api: %{status: status}})
       when status in [:protected, :changed],
       do: "#{Standards.title(through)} + API required"

  defp policy(report), do: "#{Standards.title(report.protected)} required"

  defp api_summary(%{status: :none}),
    do: "API tests  0 · none · mix plumbline.api.generate MyModule"

  defp api_summary(%{status: :changed} = api),
    do:
      "API tests  #{api.count} · changed · #{api.result} · restore the approved files or request review"

  defp api_summary(%{result: :failed} = api),
    do: "API tests  #{api.count} · #{api.status} · failed · mix test test/plumbline"

  defp api_summary(api),
    do: "API tests  #{api.count} · #{api.status} · #{api.result} · test/plumbline"

  defp failure_summary([]), do: []
  defp failure_summary(failures), do: "Failed     #{Enum.join(failures, ", ")}"

  defp advisory_summary([]), do: []
  defp advisory_summary(advisories), do: "Advisory   #{Enum.join(advisories, ", ")}"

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

  defp describe({_, _, nil} = entry, report), do: Report.describe(entry, report)

  defp describe(entry, report) do
    role =
      if Standards.advisory?(Plan.id(entry), report.protected), do: "advisory", else: "required"

    "#{Report.describe(entry, report)} · #{role}"
  end

  defp adoption(:plumbline, _), do: "self"

  defp adoption(_, deps) do
    if :plumbline in deps, do: "direct dependency", else: "no direct dependency"
  end

  defp references(aliases) do
    names =
      for {name, commands} <- aliases, "plumbline.ci" in List.wrap(commands), do: to_string(name)

    workflows =
      Path.wildcard(".github/workflows/*.{yml,yaml}")
      |> Enum.filter(&mentions_task?(&1, ["plumbline.ci" | names]))

    summarize(Enum.map(names, &"mix #{&1} alias") ++ workflows)
  end

  defp mentions_task?(file, names) do
    tasks = Enum.map_join(names, "|", &Regex.escape/1)
    pattern = ~r/\bmix\s+(?:#{tasks})(?=$|[\s;&|"'])/

    case File.read(file) do
      {:ok, body} ->
        body
        |> String.split("\n")
        |> Enum.any?(&Regex.match?(pattern, hd(String.split(&1, "#", parts: 2))))

      _ ->
        false
    end
  end

  defp summarize([]), do: "none found"
  defp summarize(items), do: Enum.join(items, ", ")
end
