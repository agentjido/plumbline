defmodule Plumbline.Plugins.LLM.GroupingEvalTest do
  # Offline evaluation for grouped reviews (agentjido/plumbline#41).
  #
  # A reference set with confirmed findings and clean controls is fixed before
  # any reply exists. Synthetic independent and grouped replies then go through
  # the same replay path as saved model replies, and each question is scored
  # against the reference. Synthetic replies validate the scorer and replay
  # classification. They say nothing about the quality of a real model.
  use ExUnit.Case
  alias Plumbline.Plugins.LLM.{Question, Trials}

  @moduletag :tmp_dir
  @group "jido_correctness"
  @questions ~w(jido_unused jido_error_handling jido_test_quality)

  @readme "Parse a port with ReviewFixture.parse/1."

  @lib """
  defmodule ReviewFixture do
    def parse(text), do: String.to_integer(text)
    def legacy, do: :unused
    def ok(value), do: {:ok, value}
  end
  """

  @test_source """
  defmodule ReviewFixtureTest do
    use ExUnit.Case
    test "parses a port", do: assert(ReviewFixture.parse("80") == 80)
  end
  """

  # Each expected finding has one owning question. Controls are lines a
  # reviewer must not report.
  @reference %{
    findings: [
      %{
        id: "E1",
        question: "jido_error_handling",
        file: "lib/review_fixture.ex",
        line: 2,
        quote: "def parse(text), do: String.to_integer(text)",
        important: true
      },
      %{
        id: "U1",
        question: "jido_unused",
        file: "lib/review_fixture.ex",
        line: 3,
        quote: "def legacy, do: :unused",
        important: false
      },
      %{
        id: "T1",
        question: "jido_test_quality",
        file: "test/review_fixture_test.exs",
        line: 3,
        quote: ~s[test "parses a port", do: assert(ReviewFixture.parse("80") == 80)],
        important: true
      }
    ],
    controls: [
      %{file: "lib/review_fixture.ex", line: 4, quote: "def ok(value), do: {:ok, value}"},
      %{file: "README.md", line: 1, quote: @readme}
    ]
  }

  test "the reference identifies each finding once and matches the reviewed source", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      assert check_reference!(@reference) == :ok
      [first | _] = @reference.findings

      for invalid <- [
            %{@reference | findings: [first, %{first | id: "E2", question: "jido_unused"}]},
            %{@reference | findings: [first, %{first | id: "E1", line: 3}]},
            %{@reference | findings: [%{first | quote: "def parse(text)"}]},
            %{@reference | controls: [Map.take(first, [:file, :line, :quote])]},
            %{@reference | findings: [%{first | question: "jido_docs"}]}
          ] do
        assert_raise ArgumentError, fn -> check_reference!(invalid) end
      end
    end)
  end

  test "grouping one session loses an important finding that separate sessions catch", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      independent =
        run_independent(%{
          "jido_unused" => answer([reported("U1"), control(0)]),
          "jido_error_handling" => answer([reported("E1")]),
          "jido_test_quality" => answer([reported("T1")])
        })

      grouped =
        run_grouped(%{
          "jido_unused" => %{answer([]) | "complete" => false},
          "jido_error_handling" => answer([reported("E1")]),
          "jido_test_quality" => answer([])
        })

      result = compare(independent, grouped)

      assert result.independent.scores == %{
               "jido_error_handling" => counts(:scored, tp: 1),
               "jido_test_quality" => counts(:scored, tp: 1),
               "jido_unused" => counts(:scored, tp: 1, fp: 1, control: 1)
             }

      assert result.grouped.scores == %{
               "jido_error_handling" => counts(:scored, tp: 1),
               "jido_test_quality" => counts(:scored, miss: 1),
               "jido_unused" => counts(:unknown, unknown: 1)
             }

      assert result.lost == ["T1"]
      assert result.shareable == ["jido_error_handling"]

      # Each selected file appears once in a grouped prompt, so one session
      # sends less text than three. The fake reports no provider measurements.
      assert result.independent.measurements.sessions == 3
      assert result.grouped.measurements.sessions == 1

      assert result.grouped.measurements.input_bytes <
               result.independent.measurements.input_bytes

      for side <- [result.independent, result.grouped],
          key <- [:duration_ms, :cost_usd, :input_tokens],
          do: assert(side.measurements[key] == :unavailable)
    end)
  end

  test "a finding filed under another question is a per-question miss, not a lost finding", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      independent =
        run_independent(%{
          "jido_unused" => answer([reported("U1")]),
          "jido_error_handling" => answer([reported("E1")]),
          "jido_test_quality" => answer([reported("T1")])
        })

      grouped =
        run_grouped(%{
          "jido_unused" => answer([reported("U1")]),
          "jido_error_handling" => answer([reported("E1"), reported("T1")]),
          "jido_test_quality" => answer([])
        })

      result = compare(independent, grouped)
      assert result.grouped.scores["jido_error_handling"] == counts(:scored, tp: 1, moved: 1)
      assert result.grouped.scores["jido_test_quality"] == counts(:scored, miss: 1)
      assert result.lost == []
      assert result.shareable == ["jido_unused", "jido_error_handling"]
    end)
  end

  test "invalid, stale, mismatched and interrupted replies stay separate from passes", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      good = %{
        "jido_unused" => answer([reported("U1")]),
        "jido_error_handling" => answer([reported("E1")]),
        "jido_test_quality" => answer([reported("T1")])
      }

      independent = run_independent(good)

      # One member cites a line that does not match the source.
      bad = %{reported("T1") | "quote" => "assert true"}
      grouped = run_grouped(%{good | "jido_test_quality" => answer([bad])}, "invalid")
      assert statuses(grouped) == %{"jido_test_quality" => :invalid}
      assert compare(independent, grouped).lost == []
      assert compare(independent, grouped).grouped.scores["jido_test_quality"].unknown == 1

      # A separate session with the same invalid citation fails replay.
      collect("jido_test_quality", "invalid_single", answer([bad]))

      assert statuses(replay("jido_test_quality", "invalid_single")) == %{
               "jido_test_quality" => :invalid
             }

      # A row left at "started" never finished its session.
      run_grouped(good, "interrupted", replay: false)
      row = Path.join("interrupted", "01.json")
      File.write!(row, JSON.encode!(%{read_row(row) | "status" => "started"}))
      assert statuses(replay(@group, "interrupted")) == all(:interrupted)

      # A truncated reply cannot supply evidence.
      run_grouped(good, "truncated", replay: false)
      row = Path.join("truncated", "01.json")
      File.write!(row, JSON.encode!(Map.put(read_row(row), "stop_reason", "max_tokens")))
      assert statuses(replay(@group, "truncated")) == all(:interrupted)

      # A reply saved for one prompt cannot be replayed as another.
      collect("jido_unused", "mismatch", good["jido_unused"])
      assert statuses(replay(@group, "mismatch")) == all(:stale)

      # Changing a reviewed source makes the saved group stale.
      run_grouped(good, "stale", replay: false)
      File.write!("lib/review_fixture.ex", String.replace(@lib, ":unused", ":gone"))
      stale = replay(@group, "stale")
      assert statuses(stale) == all(:stale)
      File.write!("lib/review_fixture.ex", @lib)

      for {_, score} <- compare(independent, stale).grouped.scores,
          do: assert(score == counts(:stale, unknown: 1))

      assert compare(independent, stale).shareable == []
    end)
  end

  test "provider measurements are summed only when every session reports them", %{tmp_dir: dir} do
    project(dir, fn ->
      meta = %{duration_ms: 1200, total_cost_usd: 0.25, usage: %{input_tokens: 900}}
      collect(@group, "measured", %{"reviews" => Map.new(@questions, &{&1, answer([])})}, meta)
      measured = replay(@group, "measured").measurements

      assert Map.take(measured, ~w(duration_ms cost_usd input_tokens sessions)a) ==
               %{duration_ms: 1200, cost_usd: 0.25, input_tokens: 900, sessions: 1}

      row = Path.join("measured", "01.json")
      File.write!(row, JSON.encode!(Map.delete(read_row(row), "total_cost_usd")))
      assert replay(@group, "measured").measurements.cost_usd == :unavailable
    end)
  end

  # Replay

  defp run_independent(answers) do
    runs =
      for name <- @questions do
        dir = "independent_" <> name
        collect(name, dir, answers[name])
        replay(name, dir)
      end

    %{
      outcomes: runs |> Enum.map(& &1.outcomes) |> Enum.reduce(&Map.merge/2),
      measurements: runs |> Enum.map(& &1.measurements) |> sum_measurements()
    }
  end

  defp run_grouped(answers, dir \\ "grouped", opts \\ []) do
    collect(@group, dir, %{"reviews" => answers})
    if Keyword.get(opts, :replay, true), do: replay(@group, dir)
  end

  # Classify each question before scoring. Only a complete, valid and current
  # reply can count true positives, false positives and misses.
  defp replay(name, dir) do
    plan = JSON.decode!(File.read!(Path.join(dir, "prompts.json")))
    rows = for path <- Path.wildcard(Path.join(dir, "[0-9]*.json")), do: read_row(path)
    names = members(name)

    outcomes =
      if length(rows) < plan["trials"] or Enum.any?(rows, &interrupted?/1),
        do: Map.new(names, &{&1, :interrupted}),
        else: replay_outcomes(name, dir, names)

    %{outcomes: outcomes, measurements: measure(plan, rows)}
  end

  # Replay raises for a wrong or stale prompt and for an invalid reply.
  defp replay_outcomes(name, dir, names) do
    result = Question.replay(Trials.target!(name), dir)
    reviews = if names == [name], do: %{name => result}, else: result.reviews
    Map.new(reviews, fn {member, review} -> {member, outcome(review)} end)
  rescue
    error in Mix.Error ->
      status = if error.message =~ "stale", do: :stale, else: :invalid
      Map.new(names, &{&1, status})
  end

  defp read_row(path), do: JSON.decode!(File.read!(path))
  defp interrupted?(row), do: row["status"] != "ok" or row["stop_reason"] not in [nil, "end_turn"]
  defp members(@group), do: @questions
  defp members(name), do: [name]

  defp outcome(%{summaries: _, complete: true, findings: findings}),
    do: {:scored, reported_locations(findings)}

  defp outcome(%{summaries: _, findings: findings}), do: {:unknown, reported_locations(findings)}
  defp outcome(_), do: :invalid

  # Replay keeps earlier findings with reported: false. Score only this reply.
  defp reported_locations(findings),
    do:
      for(
        item <- findings,
        item["reported"],
        into: MapSet.new(),
        do: {item["file"], item["line"]}
      )

  defp measure(plan, rows) do
    %{
      sessions: length(rows),
      input_bytes: byte_size(plan["question"]) * length(rows),
      duration_ms: total(rows, & &1["duration_ms"]),
      cost_usd: total(rows, & &1["total_cost_usd"]),
      input_tokens: total(rows, &get_in(&1, ["usage", "input_tokens"]))
    }
  end

  defp sum_measurements(list) do
    Map.new(hd(list), fn {key, _} ->
      values = Enum.map(list, & &1[key])
      {key, if(:unavailable in values, do: :unavailable, else: Enum.sum(values))}
    end)
  end

  defp total(rows, read) do
    values = Enum.map(rows, read)
    if rows != [] and Enum.all?(values, &is_number/1), do: Enum.sum(values), else: :unavailable
  end

  # Scoring

  defp check_reference!(%{findings: findings, controls: controls}) do
    ids = Enum.map(findings, & &1.id)
    keys = Enum.map(findings, &{&1.file, &1.line})
    control_keys = Enum.map(controls, &{&1.file, &1.line})

    cond do
      ids != Enum.uniq(ids) or keys != Enum.uniq(keys) ->
        raise ArgumentError, "Each expected finding must appear once"

      Enum.any?(control_keys, &(&1 in keys)) ->
        raise ArgumentError, "A clean control cannot be an expected finding"

      Enum.any?(findings, &(&1.question not in @questions)) ->
        raise ArgumentError, "Each finding needs a question in #{@group}"

      Enum.any?(findings ++ controls, &(source_line(&1) != &1.quote)) ->
        raise ArgumentError, "A reference quote does not match its source line"

      true ->
        :ok
    end
  end

  defp source_line(%{file: file, line: line}),
    do: file |> File.read!() |> String.split(~r/\R/u) |> Enum.at(line - 1) |> String.trim()

  defp compare(independent, grouped) do
    check_reference!(@reference)
    a = score(independent)
    b = score(grouped)

    found = fn run ->
      for {_, {:scored, locations}} <- run.outcomes,
          location <- locations,
          into: MapSet.new(),
          do: location
    end

    {seen, kept} = {found.(independent), found.(grouped)}

    lost =
      for item <- @reference.findings,
          item.important,
          {item.file, item.line} in seen,
          {item.file, item.line} not in kept,
          b.scores[item.question].status == :scored,
          do: item.id

    lost_by = for item <- @reference.findings, item.id in lost, do: item.question

    # A question can share a session when grouping keeps it scorable, loses
    # no important finding, and adds no miss or false positive for it.
    shareable =
      for name <- @questions,
          b.scores[name].status == :scored,
          name not in lost_by,
          b.scores[name].miss <= a.scores[name].miss,
          b.scores[name].fp <= a.scores[name].fp,
          do: name

    %{independent: a, grouped: b, lost: lost, shareable: shareable}
  end

  # A reference finding reported under another question is "moved": a miss for
  # its own question, but not a false positive for the session.
  defp score(run) do
    controls = MapSet.new(@reference.controls, &{&1.file, &1.line})
    known = MapSet.new(@reference.findings, &{&1.file, &1.line})

    scores =
      for name <- @questions, into: %{} do
        expected =
          for item <- @reference.findings,
              item.question == name,
              into: MapSet.new(),
              do: {item.file, item.line}

        score =
          case run.outcomes[name] do
            {:scored, found} ->
              extra = MapSet.difference(found, expected)
              false_positives = MapSet.difference(extra, known)

              counts(:scored,
                tp: MapSet.size(MapSet.intersection(found, expected)),
                fp: MapSet.size(false_positives),
                moved: MapSet.size(MapSet.intersection(extra, known)),
                miss: MapSet.size(MapSet.difference(expected, found)),
                control: MapSet.size(MapSet.intersection(false_positives, controls))
              )

            {:unknown, _} ->
              counts(:unknown, unknown: MapSet.size(expected))

            status ->
              counts(status, unknown: MapSet.size(expected))
          end

        {name, score}
      end

    %{scores: scores, measurements: run.measurements}
  end

  defp counts(status, values),
    do:
      Map.merge(
        %{status: status, tp: 0, fp: 0, moved: 0, miss: 0, unknown: 0, control: 0},
        Map.new(values)
      )

  defp statuses(run) do
    for {name, outcome} <- run.outcomes,
        status = if(is_tuple(outcome), do: elem(outcome, 0), else: outcome),
        status != :scored,
        into: %{},
        do: {name, status}
  end

  defp all(status), do: Map.new(@questions, &{&1, status})

  # Fixtures

  defp project(dir, run) do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule ReviewFixture.MixProject do
      use Mix.Project
      def project, do: [app: :review_fixture, version: "0.1.0"]
    end
    """)

    Mix.Project.in_project(:review_fixture, dir, [build_path: Path.join(dir, "build")], fn _ ->
      File.mkdir_p!("lib")
      File.mkdir_p!("test")
      File.write!("README.md", @readme)
      File.write!("lib/review_fixture.ex", @lib)
      File.write!("test/review_fixture_test.exs", @test_source)
      run.()
    end)
  end

  # Each saved reply answers exactly the prompt that replay rebuilds.
  defp collect(name, dir, answer, meta \\ %{}) do
    prompts = Question.prompts(Trials.target!(name), model: "offline", trials: 1)

    Trials.collect(prompts, dir, fn "offline", text ->
      assert text == prompts["question"]
      reply = Map.merge(%{is_error: false, result: JSON.encode!(answer)}, meta)
      {JSON.encode!(reply), 0}
    end)
  end

  defp reported(id) do
    item = Enum.find(@reference.findings, &(&1.id == id))
    finding(item.file, item.line, item.quote)
  end

  defp control(index) do
    item = Enum.at(@reference.controls, index)
    finding(item.file, item.line, item.quote)
  end

  defp finding(file, line, quote) do
    %{
      "file" => file,
      "line" => line,
      "quote" => quote,
      "claim" => "Synthetic finding at #{file}:#{line}",
      "rationale" => "Synthetic fixture",
      "verify" => "Compare with the reference set"
    }
  end

  defp answer(items), do: %{"complete" => true, "summary" => "Reviewed", "findings" => items}
end
