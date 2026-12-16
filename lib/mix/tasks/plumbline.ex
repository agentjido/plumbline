defmodule Mix.Tasks.Plumbline do
  use Mix.Task
  alias Mix.Tasks.Plumbline.Step
  alias Plumbline.Climb
  alias Plumbline.Plan
  alias Plumbline.Plugins.Coverage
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

          Steps: coverage api examples usage_rules components obligations performance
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
      "Detected   #{detected(project, deps)}",
      "Checks and settings",
      Enum.map(report.plan, &describe(&1, report))
    ]

    lines |> List.flatten() |> Enum.join("\n") |> Mix.shell().info()
  end

  defp agent(report) do
    IO.puts(
      JSON.encode!(%{
        state: report.state,
        measured: report.measured,
        coverage: report.coverage,
        advisories: report.advisories,
        failures: report.failures,
        next: report.next,
        steps: report.practices
      })
    )
  end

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

  defp result(id, problems, _) do
    if id == Standards.owner("doctor") and length(problems) > 1,
      do: "#{length(problems)} modules need work · mix plumbline.climb",
      else: Enum.join(problems, " ")
  end

  defp describe({key, reason, nil}, _), do: "  off  #{label(key)} #{reason}"

  defp describe(entry, report) do
    role =
      if Standards.advisory?(Plan.id(entry), report.protected), do: "advisory", else: "required"

    "#{description(entry, report)} · #{role}"
  end

  defp description({:coverage, reason, {_, policy}}, report),
    do: "  on   #{label(:coverage)} #{policy} · #{reason} · #{coverage_result(report)}"

  defp description({key, reason, {:credo, _, [_]}}, _),
    do: "  on   #{label(key)} 1 Credo rule · #{reason}"

  defp description({key, reason, {:credo, _, rules}}, _),
    do: "  on   #{label(key)} #{length(rules)} Credo rules · #{reason}"

  defp description({key, reason, {_, policy}}, _),
    do: "  on   #{label(key)} #{policy} · #{reason}"

  defp coverage_result(%{state: :measured, coverage: nil}), do: "no local measurement"

  defp coverage_result(%{state: :measured, coverage: pct}),
    do: "last CI #{:erlang.float_to_binary(pct * 1.0, decimals: 2)}%"

  defp coverage_result(_), do: Coverage.last_result()

  defp label(key), do: key |> inspect() |> String.trim_leading(":") |> String.pad_trailing(17)

  defp adoption(:plumbline, _), do: "self"

  defp adoption(_, deps) do
    if :plumbline in deps, do: "direct dependency", else: "no direct dependency"
  end

  defp detected(project, deps) do
    files =
      Enum.filter(
        ~w(.plumbline.exs .formatter.exs .credo.exs config/.credo.exs .doctor.exs),
        &File.regular?/1
      )

    settings = for key <- [:dialyzer, :xref], project[key] not in [nil, []], do: "mix.exs #{key}"

    tools = Enum.filter(~w(boundary covenant burnish ragex)a, &(&1 in deps))

    summarize(files ++ settings ++ tools)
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
