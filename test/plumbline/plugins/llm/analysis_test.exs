defmodule Plumbline.Plugins.LLM.AnalysisTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Mix.Tasks.Plumbline.Llm
  alias Plumbline.Plugins.LLM.{Score, Trials}

  @moduletag :tmp_dir

  test "compare shows gains and regressions within each model and context", %{tmp_dir: dir} do
    report = fixture(dir)
    base = save(dir, "base", fail(report, [1, 2], "registration"))
    candidate = save(dir, "candidate", fail(report, [3], "contract"))
    args = ["custom_plugin", "--compare", base, candidate]
    result = agent(args)
    assert result["complete"] == %{"before" => 18, "after" => 19, "delta" => 1}
    assert result["status"] =~ "Same prompts"
    assert result["outcome"] == "Inconclusive"
    assert [readme, rules, _, _] = result["conditions"]
    assert readme["scenarios"]["registration"]["delta"] == 1
    assert rules["scenarios"]["contract"]["delta"] == -1
    assert capture_io(fn -> Llm.run(args) end) =~ "opus/rules complete 5->4  contract 5->4"
    assert_raise Mix.Error, fn -> Llm.run(args ++ ["--live", dir]) end
  end

  test "diagnose links recurring scenarios and separates compilation and infrastructure", %{
    tmp_dir: dir
  } do
    target = Trials.target!("custom_plugin")
    prompts = Trials.prompts(target)
    saved = Path.join(dir, "answers")

    Trials.collect(prompts, saved, fn _, _ ->
      {JSON.encode!(%{is_error: false, result: "```elixir\nbad\n```"}), 0}
    end)

    File.rm!(Path.join(saved, "01.json"))
    File.write!(Path.join(saved, "02.json"), JSON.encode!(%{status: "unavailable"}))
    report = Score.replay(target, saved, fn _ -> {:compilation, "bad syntax"} end)
    refute report.current
    assert report.complete == 0
    file = save(dir, "errors", report)
    errors = agent(["custom_plugin", "--diagnose", file])
    assert errors["counts"] == %{"compilation" => 18, "infrastructure" => 2}
    assert errors["scenarios"] == []
    assert errors["message"] =~ "bad syntax"
    assert errors["message"] =~ "No complete reply"

    assert_raise Mix.Error, ~r/Incomplete trial 1/, fn ->
      agent(["custom_plugin", "--compare", file, file])
    end

    timeout = Score.replay(target, saved, fn _ -> Mix.raise("timeout") end)
    assert List.last(timeout.trials)["reason"] == "timeout"

    examples = fixture(dir) |> fail([1, 3], "contract") |> fail([3], "single_read")
    path = save(dir, "behavior", examples)
    diagnosis = agent(["custom_plugin", "--diagnose", path])
    assert diagnosis["counts"] == %{"behavioral" => 2}
    assert [%{"count" => 2, "example" => answer}, %{"count" => 1}] = diagnosis["scenarios"]
    assert answer == Path.join(dir, "01.json")
    assert List.last(diagnosis["failures"])["scenarios"] == ["contract", "single_read"]
  end

  test "mismatched inputs and missing results cannot count", %{tmp_dir: dir} do
    report = fixture(dir)
    [row | rest] = report["trials"]
    base = save(dir, "base", report)

    for {bad, pattern} <- [
          {%{report | "tests_sha256" => "changed"}, ~r/acceptance/},
          {%{report | "task_sha256" => "changed"}, ~r/task/},
          {%{report | "trials" => rest}, ~r/trial count/},
          {%{report | "trials" => [%{row | "models" => ["other"]} | rest]}, ~r/model versions/},
          {%{report | "trials" => [%{row | "prompt_sha256" => "other"} | rest]}, ~r/Mixed/},
          {%{report | "trials" => [%{row | "results" => %{}} | rest]}, ~r/trial 1/}
        ] do
      file = save(dir, "bad", bad)

      assert_raise Mix.Error, pattern, fn ->
        Llm.run(["custom_plugin", "--compare", base, file])
      end
    end
  end

  test "validation needs a held-out task, matching tests and separate generations", %{
    tmp_dir: dir
  } do
    report = fixture(dir, "beginner")

    before =
      update_in(report["trials"], fn rows ->
        for row <- rows do
          row = if row["context"] == "rules", do: Map.put(row, "prompt_sha256", "old"), else: row
          Map.update!(row, "session", &("old-" <> &1))
        end
      end)

    base = save(dir, "base", fail(before, [2, 3], "contract"))
    candidate = save(dir, "candidate", report)
    args = ["custom_plugin", "--validate", base, candidate]
    assert_raise Mix.Error, ~r/held-out/, fn -> Llm.run(args) end
    variant = args ++ ["--prompt", "beginner"]
    assert agent(variant)["status"] == "Fresh generations"
    assert agent(variant)["outcome"] == "More complete answers"
    save(dir, "candidate", fail(report, [2, 3], "contract"))
    assert agent(variant)["outcome"] == "No gain in complete answers"
    save(dir, "candidate", fail(report, [2, 3], "green"))
    assert agent(variant)["outcome"] == "Regression"
    save(dir, "candidate", %{report | "current" => false})
    assert agent(variant)["status"] =~ "Stale"

    save(
      dir,
      "candidate",
      update_in(report["trials"], &Enum.map(&1, fn row -> Map.delete(row, "session") end))
    )

    assert agent(variant)["status"] =~ "independent"

    save(
      dir,
      "candidate",
      update_in(report["trials"], &Enum.map(&1, fn row -> Map.delete(row, "models") end))
    )

    save(
      dir,
      "base",
      update_in(before["trials"], &Enum.map(&1, fn row -> Map.delete(row, "models") end))
    )

    assert agent(variant)["status"] =~ "Unknown models"
  end

  defp fixture(dir, prompt \\ nil) do
    target = Trials.target!("custom_plugin", prompt)
    results = Map.new(target.scenarios, &{&1, true})

    rows =
      for row <- Trials.plan(Trials.prompts(target)) do
        Map.merge(row, %{
          "results" => results,
          "models" => [row["model"]],
          "session" => to_string(row["index"])
        })
      end

    %{
      "directory" => dir,
      "target" => target.name,
      "current" => true,
      "prompt" => prompt,
      "tests_sha256" => Trials.hash(File.read!(target.tests)),
      "task_sha256" => Trials.hash(File.read!(target.task)),
      "trials" => rows
    }
  end

  defp fail(report, indices, scenario) do
    rows =
      for row <- report["trials"] do
        if row["index"] in indices, do: put_in(row["results"][scenario], false), else: row
      end

    %{report | "trials" => rows}
  end

  defp save(dir, name, report) do
    file = Path.join(dir, name)
    File.write!(file, JSON.encode!(report))
    file
  end

  defp agent(args), do: capture_io(fn -> Llm.run(["--agent" | args]) end) |> JSON.decode!()
end
