defmodule Plumbline.Recommendation do
  @moduledoc false
  alias Plumbline.{Assessment, Prompt}
  alias Plumbline.Plugins.LLM.Findings

  @doc "Build ordered repair suggestions and verification commands for unmet checks."
  @spec gaps(Assessment.t(), Plumbline.Standard.t(), String.t() | nil) :: [map()]
  def gaps(assessment, standard, github) do
    checks = Map.new(standard.checks, &{&1.id, &1})

    assessment
    |> Assessment.climb()
    |> Enum.flat_map(&expand/1)
    |> order_reviews()
    |> consolidate()
    |> Enum.map(fn row ->
      row = Map.put(row, :error, assessment.errors[row.fact])
      selector = String.replace_prefix(row.id, standard.id <> ".", "")
      verify = ["mix", "plumbline", "--only", selector]

      verify =
        if github && String.starts_with?(row.fact, "github."),
          do: verify ++ ["--github", github],
          else: verify

      {plugin, _} = checks[row.id].metadata[:provider] || {nil, []}
      {step, command} = advice(plugin, row, verify)
      prompt = prompt(plugin, row, command)

      fields = [:review, :id, :fact, :status, :action, :actual, :rule, :gap, :unit, :reason]

      row
      |> Map.take(if row.error, do: [:error | fields], else: fields)
      |> Map.merge(finding_fields(row))
      |> Map.merge(Map.take(row, [:related]))
      |> Map.merge(verification(row, command))
      |> Map.merge(%{next_step: step, verify: command, prompt: prompt})
      |> string_keys()
    end)
  end

  defp string_keys(map), do: Map.new(map, fn {key, value} -> {Atom.to_string(key), value} end)

  defp expand(%{review: true, evidence: %{findings: items}} = row) do
    findings =
      for item <- items,
          Findings.open?(item),
          do:
            Map.merge(row, %{
              finding: item,
              finding_id: item["id"],
              finding_status: item["status"]
            })

    if row.status == :unknown, do: [row | findings], else: findings
  end

  defp expand(row), do: [row]

  # Assessment.climb/1 puts all reviews after the required checks.
  defp order_reviews(rows) do
    {checks, reviews} = Enum.split_while(rows, &(&1[:review] != true))
    checks ++ Enum.sort_by(reviews, &priority/1)
  end

  defp priority(%{finding_status: "confirmed"}), do: 0
  defp priority(%{finding_id: _}), do: 1
  defp priority(%{status: :unknown}), do: 2
  defp priority(_), do: 1

  defp verification(%{finding_id: _}, []), do: %{verification: "human"}
  defp verification(%{finding_id: _}, ["mix", "test" | _]), do: %{verification: "test"}
  defp verification(%{finding_id: _}, _), do: %{verification: "inspection"}

  defp verification(%{evidence: %{review: name}}, []),
    do: %{verification: "evidence", review_name: name}

  defp verification(_, _), do: %{}

  defp finding_fields(%{finding: item}) do
    %{
      finding_id: item["id"],
      finding_status: item["status"],
      file: item["file"],
      line: item["line"],
      quote: item["quote"],
      confirmation: item["confirmation"],
      claim: item["claim"],
      rationale: item["rationale"],
      suggested_verification: item["verify"]
    }
  end

  defp finding_fields(_), do: %{}

  defp consolidate(rows) do
    groups = Enum.group_by(rows, &action/1)

    # Several issues from one question at the same location are ambiguous.
    # Only combine independent questions with one matching report each.
    for row <- rows,
        representative = representative(groups[action(row)], row),
        representative != :skip,
        do: representative
  end

  defp representative([%{finding_id: _} = first, _ | _] = items, row) do
    cond do
      Enum.uniq_by(items, & &1.fact) != items ->
        row

      row != first ->
        :skip

      true ->
        related = Enum.map(tl(items), &string_keys(Map.put(finding_fields(&1), :fact, &1.fact)))
        Map.put(row, :related, related)
    end
  end

  defp representative([first | _], row), do: if(row == first, do: first, else: :skip)

  defp action(%{finding: item}) do
    claim = String.downcase(item["claim"])
    # Group the same cited API across questions. Keep every decision independent.
    key =
      case Regex.scan(~r/[\w.?!]+\/\d+/, claim) do
        [[api]] -> {:api, api}
        _ -> claim |> String.trim_trailing(".") |> String.split()
      end

    {:finding, item["file"], item["line"], key}
  end

  defp action(%{review: true, status: :unknown, evidence: %{review: name}}),
    do: {:review, name}

  defp action(%{action: :investigate} = row), do: {row.fact, :investigate}
  defp action(row), do: {row.fact, row.action, row.rule}

  defp advice(plugin, row, verify) do
    recommendation = if function_exported?(plugin, :recommend, 1), do: plugin.recommend(row)

    case recommendation do
      {step, command} -> {step, command}
      step -> {step || default(row), verify}
    end
  end

  defp prompt(plugin, row, verify) do
    # Findings and next_step can contain text from an external command.
    input = row |> Map.drop([:evidence, :error, :finding]) |> Map.put(:verify, verify)
    custom = if function_exported?(plugin, :prompt, 1), do: plugin.prompt(input)
    custom || default_prompt(input)
  end

  defp default_prompt(row) do
    task =
      case row do
        %{status: :unknown} ->
          "Investigate why #{row.id} has no usable evidence. Restore the measurement. Do not change behavior."

        _ ->
          "Reproduce the failure of the required check #{row.id}. Fix its cause with the smallest change that satisfies the rule."
      end

    Prompt.gap(row, "#{task} Run `#{Enum.join(row.verify, " ")}` and report the result.")
  end

  defp default(%{error: :timeout} = row),
    do: "Retry the read of #{row.evidence[:source] || row.fact} after the timeout."

  defp default(%{error: :launch_failed} = row),
    do: "Check the executable for #{row.fact}. #{row.evidence[:output]}"

  defp default(%{error: error} = row) when is_binary(error),
    do: "Investigate #{row.fact}. #{error}"

  defp default(%{status: :unknown} = row), do: "Investigate missing evidence for #{row.fact}."
  defp default(%{evidence: %{findings: [first | _]}}), do: first

  defp default(%{evidence: %{command: command}}),
    do: "Review the output of #{Enum.join(command, " ")}."

  defp default(row), do: "Review #{row.fact}."

  @doc "Add the first reported source location to a repair suggestion."
  @spec at(map(), String.t()) :: String.t() | nil
  def at(%{status: :unknown}, _), do: nil

  def at(row, step) do
    output = String.replace(row.evidence[:output] || "", ~r/\e\[[0-9;]*m/, "")
    location = Regex.run(~r/[\w.\/-]+\.exs?:\d+(?::\d+)?\b/, output)

    case location || Regex.run(~r/[\w.\/-]+\.exs?\b/, output) do
      [file] -> "#{step} Start at #{file}."
      nil -> step
    end
  end
end
