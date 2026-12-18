defmodule Plumbline.Terminal do
  @moduledoc "Display the checks in each quality level and the final CI decision."

  alias Plumbline.Executor
  alias Plumbline.Ladder
  alias Plumbline.Plan
  alias Plumbline.Report
  alias Plumbline.Runner
  alias Plumbline.Standards
  alias Plumbline.Terminal.Diagnostics
  alias Plumbline.Terminal.Spinner

  @actions %{
    "compile" => "Compiling",
    "format" => "Checking format",
    "deps.unlock" => "Checking dependencies",
    "xref" => "Checking cycles",
    "credo" => "Credo",
    "plumbline_credo" => "Plumbline Credo",
    "coverage" => "Running tests",
    "doctor" => "Doctor",
    "dialyzer" => "Dialyzer",
    "api" => "API tests",
    "obligations" => "Behavior cases"
  }

  @doc "Run a fresh assessment with a compact human report."
  @spec run(function()) :: :ok
  def run(command \\ &System.cmd/3) do
    {report, details} =
      Runner.assess(&Plan.current/0, fn checks, lock ->
        checks
        |> Enum.chunk_by(&Standards.owner(&1.id))
        |> Enum.flat_map(&group(&1, command, lock))
        |> Enum.unzip()
      end)

    finish(report, List.flatten(details))
  end

  defp group([first | _] = checks, command, lock) do
    level = Standards.owner(first.id)
    pairs = Enum.map(checks, &measure(&1, command))
    display(level, Enum.zip(checks, pairs), lock)

    for {row, output} <- pairs, do: {row, Diagnostics.lines(row, output)}
  end

  defp measure(%{id: id} = check, command) do
    label = title(Standards.owner(id) || independent(id))
    action = Map.get(@actions, id, "Running")

    {row, log} =
      Spinner.run(Spinner.width(), label, action, fn -> Executor.capture(check, command) end)

    {row, Diagnostics.clean(log)}
  end

  defp independent(id) when id in ~w(api obligations), do: :contracts
  defp independent(id), do: id

  defp display(nil, entries, lock) do
    {contracts, others} =
      Enum.split_with(entries, fn {check, _} -> check.id in ~w(api obligations) end)

    if contracts != [], do: display(:contracts, contracts, lock)
    for {check, _} = entry <- others, do: display(check.id, [entry], lock)
  end

  defp display(level, entries, lock) do
    {checks, pairs} = Enum.unzip(entries)
    failed = for {%{exit_code: code, id: id}, _} <- pairs, code != 0, do: id
    {mark, text} = summary(failed, level, checks, pairs, lock)
    IO.puts(["  ", mark, " ", String.pad_trailing(title(level), 14), " ", text])
    for {%{id: "obligations"} = row, _} <- pairs, line <- Report.scenarios(row), do: IO.puts(line)
  end

  defp title(:contracts), do: "Contracts"
  defp title(name) when is_binary(name), do: name
  defp title(level), do: Standards.title(level)

  defp summary(failed, :tested, [check], [{row, _}] = pairs, lock) do
    gap = Ladder.gap(:coverage, {check.id, check.spec}, row, lock[:floor])

    cond do
      gap -> {failure_mark(row, lock), gap}
      failed != [] -> {failure_mark(row.id, lock), "Test run failed"}
      true -> {Spinner.color(:green, "✓"), success(:tested, %{}, pairs)}
    end
  end

  defp summary([], level, checks, pairs, _) do
    settings = Map.new(checks, &{&1.id, &1.spec.settings})
    {Spinner.color(:green, "✓"), success(level, settings, pairs)}
  end

  defp summary([first | _] = failed, :readable, _, pairs, lock) do
    counts =
      for {%{exit_code: code} = row, output} <- pairs,
          code != 0,
          do: row.metrics["findings"] || length(Diagnostics.credo(output))

    count = Enum.sum(counts)

    text =
      cond do
        0 in counts -> Enum.join(failed, ", ")
        count == 1 -> "1 Credo finding"
        true -> "#{count} Credo findings"
      end

    {failure_mark(first, lock), text}
  end

  defp summary([first | _] = failed, _, _, _, lock),
    do: {failure_mark(first, lock), Enum.join(failed, ", ")}

  defp failure_mark(id, lock) do
    if Standards.advisory?(id, lock[:through]),
      do: Spinner.color(:yellow, "!"),
      else: Spinner.color(:red, "✗")
  end

  defp success(:build, %{"compile" => _, "xref" => %{max_cycles: 0}}, _),
    do: "No warnings or cycles"

  defp success(:readable, %{"credo" => %{strict: true}}, _), do: "No Credo findings"

  defp success(:tested, _, [{row, log}]) do
    passed = count(log, ~r/^Result: (\d+) passed/m, "passed", nil)
    join([passed, "#{row.metrics["line_percent"]}% coverage"])
  end

  defp success(:documented, %{"doctor" => %{standard: true}}, _), do: "100% docs and specs"
  defp success(:type_checked, _, _), do: "No Dialyzer errors"
  defp success(:contracts, _, pairs), do: Enum.map_join(pairs, " · ", &contract/1)
  defp success(_, _, _), do: "Passed"

  defp contract({%{id: "api"}, log}),
    do: count(log, ~r/^(?:API contracts passed: |api pass · )(\d+)/m, "API tests", "API passed")

  defp contract({%{id: "obligations"}, log}) do
    case Regex.run(
           ~r/^obligations pass · \d+ tests · (\d+ passing proofs? · \d+ obligations?)$/m,
           log
         ) do
      [_, summary] -> summary
      nil -> "Behavior passed"
    end
  end

  defp count(log, pattern, label, fallback) do
    case Regex.run(pattern, log) do
      [_, "1"] -> "1 #{String.trim_trailing(label, "s")}"
      [_, n] -> "#{n} #{label}"
      nil -> fallback
    end
  end

  defp join(parts), do: parts |> Enum.reject(&is_nil/1) |> Enum.join(" · ")

  defp finish(report, details) do
    total = map_size(report.observations)
    passed = Enum.count(report.observations, fn {_, row} -> row.exit_code == 0 end)

    verdict =
      if report.failures == [],
        do: Spinner.color(:green, "PASS"),
        else: Spinner.color(:red, "FAIL")

    locks = Enum.filter(report.failures, &String.ends_with?(&1, ".lock"))
    suffix = Enum.map_join(locks, &" · #{&1}")
    IO.puts(["\n  ", verdict, "  #{passed}/#{total} checks", advisory(report.advisories), suffix])
    if details != [], do: IO.puts("")
    for line <- Enum.uniq(details), do: IO.puts("  #{line}")
    if locks != [] or report.measured == nil, do: IO.puts("  Next  #{report.next}")
    :ok
  end

  defp advisory([]), do: ""
  defp advisory([_]), do: " · 1 advisory"
  defp advisory(items), do: " · #{length(items)} advisories"
end
