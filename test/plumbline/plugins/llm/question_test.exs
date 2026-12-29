defmodule Plumbline.Plugins.LLM.QuestionTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Jido.Harness.ProcessEvent
  alias Mix.Tasks.Plumbline, as: Task
  alias Mix.Tasks.Plumbline.{Climb, Llm}
  alias Plumbline.{Config, Evidence}
  alias Plumbline.Plugins.LLM.{Question, Trials}
  alias Plumbline.Standards.JidoLLM

  @moduletag :tmp_dir
  @root "test/plumbline/evals"

  test "built-ins compose in order and stay separate from package tasks" do
    jido = Config.standard!("project", [:jido])
    local = Config.standard!("project", [:plumbline_default])
    extra = Config.standard!("project", [:jido_llm])
    refute Enum.any?(jido.checks ++ local.checks, &String.starts_with?(&1.fact, "llm."))

    names = ~w(jido_usability jido_discoverability jido_docs jido_accuracy jido_consistency
               jido_simplicity jido_unused jido_architecture jido_error_handling jido_test_quality
               jido_maintainability)
    assert Enum.map(extra.checks, & &1.fact) == Enum.map(names, &"llm.#{&1}.findings")

    for name <- names do
      [only] = Config.standard!("project", llm: [targets: [name]]).checks
      assert only in extra.checks
      assert agent([name])["message"] =~ "--- "
    end

    assert Enum.all?(extra.checks, &Plumbline.Result.review?/1)
    assert Config.standard!("project", [:jido, :jido_llm]).checks == jido.checks ++ extra.checks
    assert "first_check" in Trials.names()
    refute "jido_docs" in Trials.names()
    assert capture_io(fn -> Llm.run(["--list"]) end) =~ "jido_docs"
    assert agent(["jido_docs"])["message"] =~ "--- lib/plumbline.ex ---"
    refute agent(["jido_usability"])["message"] =~ "--- lib/plumbline.ex ---"
    assert_raise Mix.Error, fn -> Llm.run(~w(jido_docs --prompt beginner)) end
    assert_raise Mix.Error, fn -> Llm.run(~w(jido_docs --compare a b)) end
    assert_raise Mix.Error, fn -> Llm.run(~w(jido_docs --trials 2)) end
    assert_raise Mix.Error, fn -> Llm.run(~w(custom_plugin --model a)) end
    assert_raise ArgumentError, fn -> Question.prompts(Trials.target!("jido_docs"), trials: 0) end
  end

  test "each review uses the same rules for evidence and incomplete answers" do
    for {name, _} <- JidoLLM.groups() ++ JidoLLM.questions() do
      text = Question.prompts(Trials.target!(name), [])["question"]
      assert text =~ "The written spec defines the expected behavior"
      assert text =~ "counterexample"
      assert text =~ "Do not edit files"
      assert text =~ "false"
      refute text =~ "--- test/plumbline/specs/"
    end
  end

  test "review context accepts selected specs and scenarios and rejects other files", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      spec = "test/plumbline/specs/queue.md"
      feature = "test/plumbline/features/queue.feature"
      context = "#{@root}/review/context.json"
      File.mkdir_p!(Path.dirname(spec))
      File.mkdir_p!(Path.dirname(feature))
      File.write!(spec, "Limit the queue")
      File.write!(feature, "Feature: Queue")
      File.write!(context, JSON.encode!([spec, feature]))
      collect("review", answer([finding(spec, "Limit the queue")]))
      assert [%{"file" => ^spec}] = agent(~w(review --replay saved))["findings"]
      File.write!(feature, "Feature: Changed")
      assert_raise Mix.Error, ~r/stale/, fn -> Llm.run(~w(review --replay saved)) end

      linked = "test/plumbline/specs/linked.md"
      File.ln_s!(Path.expand("usage-rules.md"), linked)

      for path <- [
            linked,
            "test/plumbline/evals/review/question.md",
            "test/plumbline/specs/../notes.md",
            "test/plumbline/specs/.private.md",
            "test/plumbline/features/queue.md"
          ] do
        File.write!(context, JSON.encode!([path]))
        assert_raise Mix.Error, ~r/public project paths/, fn -> Llm.run(["review"]) end
      end
    end)
  end

  test "local questions use only selected files and a complete, current independent response", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      File.write!("#{@root}/review/context.exs", ~S(["README.md"]))
      assert Trials.names() == ["review"]
      assert agent(["review"])["message"] =~ "1 Public example"
      refute agent(["review"])["message"] =~ "secret"
      assert [%{"status" => "unknown"}] = climb()["checks"]
      assert [%{"verification" => "evidence", "verify" => []}] = climb()["gaps"]

      collect("review", answer([]))
      assert agent(["review", "--replay", "saved"])["findings"] == []
      assert [%{"status" => "met"}] = climb()["checks"]
      path = Evidence.llm("review")
      report = JSON.decode!(File.read!(path))
      [first, second] = report["answers"]

      for rows <- [[first], [nil, nil], [first, first], [%{first | "complete" => false}, second]] do
        File.write!(path, JSON.encode!(%{report | "answers" => rows}))
        assert hd(climb()["checks"])["status"] == "unknown"
      end

      File.write!(path, JSON.encode!(report))
      File.write!("README.md", "New text")
      assert hd(climb(["--fresh"])["checks"])["status"] == "unknown"
      assert_raise Mix.Error, ~r/stale/, fn -> Llm.run(~w(review --replay saved)) end
      File.write!("README.md", "Public example")
      File.write!("#{@root}/review/question.md", "Another question?")
      assert hd(climb()["checks"])["status"] == "unknown"
    end)
  end

  test "malformed answers, fabricated references and truncated runs stay unknown", %{tmp_dir: dir} do
    project(dir, fn ->
      item = finding("README.md", "Public example")
      collect("review", answer([item]))
      row = JSON.decode!(File.read!("saved/02.json"))

      for invalid <- [
            %{"complete" => false},
            %{answer([]) | "complete" => "false"},
            %{answer([%{item | "line" => 5}]) | "complete" => false},
            answer([Map.delete(item, "rationale")]),
            answer([%{item | "verify" => " "}]),
            answer([%{item | "quote" => "different"}]),
            answer([%{item | "line" => 2}]),
            answer([%{item | "file" => "test/secret.exs"}]),
            answer([nil])
          ] do
        File.write!("saved/02.json", JSON.encode!(%{row | "result" => JSON.encode!(invalid)}))

        assert_raise Mix.Error, ~r/invalid source citation/, fn ->
          Llm.run(~w(review --replay saved))
        end
      end

      File.write!("saved/02.json", JSON.encode!(Map.put(row, "stop_reason", "max_tokens")))
      assert_raise Mix.Error, ~r/Incomplete review/, fn -> Llm.run(~w(review --replay saved)) end
      File.rm!("saved/02.json")
      assert_raise Mix.Error, ~r/02.json/, fn -> Llm.run(~w(review --replay saved)) end
      refute File.exists?(Evidence.llm("review"))
      assert hd(climb()["checks"])["status"] == "unknown"
      File.write!("#{@root}/review/context.exs", ~S(["../private.ex"]))
      assert_raise Mix.Error, ~r/public project paths/, fn -> Llm.run(["review"]) end
      File.write!("#{@root}/review/context.exs", "File.write!(\"ran\", \"bad\")")
      assert_raise Mix.Error, ~r/public project paths/, fn -> Llm.run(["review"]) end
      refute File.exists?("ran")
      File.write!("#{@root}/review/task.txt", "other")
      assert_raise ArgumentError, ~r/conflicting/, fn -> Trials.target!("review") end
    end)
  end

  test "distinct questions keep independent evidence and never trust a removal request", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      File.write!(".plumbline.exs", ~S([llm: [targets: ["jido_unused", "review"]]]))
      item = finding("lib/review_fixture.ex", "def public(), do: :ok")
      collect("jido_unused", answer([Map.put(item, "verified", true)]))
      assert [%{"verified" => false}] = agent(~w(jido_unused --replay saved))["findings"]
      collect("review", answer([finding("README.md", "Public example")]), "other")
      agent(~w(review --replay other))
      report = climb()
      assert report["passed"]
      assert [%{"status" => "drift"}, %{"status" => "drift"}] = report["checks"]
      assert [first, second] = report["gaps"]
      assert first["next_step"] =~ "lib/review_fixture.ex:1"
      assert first["verify"] == ~w(mix xref graph --sink lib/review_fixture.ex --only-direct)

      for phrase <- ["public API", "dynamic dispatch", "external callers"],
          do: assert(first["prompt"] =~ phrase)

      assert second["next_step"] =~ "README.md:1"
      refute second["prompt"] =~ "delete everything"

      assert [%{"actual" => 1, "evidence" => %{"reviews" => 2, "findings" => [lead]}}, _] =
               report["checks"]

      assert lead["rationale"] == item["rationale"]
      assert lead["verify"] == item["verify"]
      refute lead["verified"]
      assert climb(["--fresh", "--limit", "1"])["gaps"] == [first]
    end)
  end

  test "one assessment row keeps all reports but climb lists open items once before limiting", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      a = finding("README.md", "Public example")
      b = %{a | "claim" => "A second issue"}
      support = %{a | "rationale" => "Another reason"}
      collect("review", answer([a, support, b]))
      [one, two] = agent(~w(review --replay saved))["findings"]
      assert length(one["support"]) == 2
      id = one["id"]
      other = two["id"]
      refute id == other
      report = climb()
      assert report["passed"]
      assert [%{"actual" => 2}] = report["checks"]
      assert [first, second] = report["gaps"]
      assert first["finding_id"] == id
      assert second["finding_id"] == other
      assert first["suggested_verification"] == a["verify"]
      assert first["verification"] == "human"
      assert first["verify"] == []
      refute first["prompt"] =~ a["verify"]
      assert first["file"] == a["file"]
      assert first["line"] == 1
      assert climb(~w(--limit 1))["gaps"] == [first]
      assert climb(["--fresh"]) == report
      human = capture_io(fn -> Climb.run(["--no-progress"]) end)

      for value <- [id, other, a["claim"], b["claim"], "README.md:1", a["verify"]],
          do: assert(human =~ value)

      assert_raise Mix.Error, ~r/Cannot resolve/, fn -> agent(["review", "--resolve", id]) end

      assert_raise Mix.Error, ~r/reason/, fn ->
        agent(["review", "--dismiss", other, "--reason", "  "])
      end

      assert_raise Mix.Error, ~r/Unknown finding/, fn -> agent(~w(review --confirm BAD)) end

      assert_raise Mix.Error, ~r/Choose one/, fn ->
        agent(["review", "--resolve", id, "--confirm", id])
      end

      agent(["review", "--confirm", id, "--reason", "Reproduced"])
      agent(["review", "--dismiss", other, "--reason", "Documented in the guide"])
      assert [%{"finding_status" => "confirmed", "finding_id" => ^id}] = climb()["gaps"]
      repeat = agent(~w(review --replay saved))

      assert [
               %{"status" => "confirmed"},
               %{"status" => "dismissed", "reason" => "Documented in the guide"}
             ] = repeat["findings"]

      assert [%{"actual" => 1}] = climb()["checks"]
      agent(["review", "--resolve", id, "--reason", "Verified locally"])
      assert climb()["gaps"] == []

      assert [%{"status" => "met", "evidence" => %{"findings" => [resolved, dismissed]}}] =
               climb()["checks"]

      assert resolved["status"] == "resolved"
      assert resolved["confirmation"] == "Reproduced"
      assert dismissed["status"] == "dismissed"
      assert resolved["support"] == one["support"]
      assert climb() == climb(["--fresh"])
    end)
  end

  test "stale reports block decisions and fresh changed citations reopen for review", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      item = finding("README.md", "Public example")
      collect("review", answer([item]))
      [first] = agent(~w(review --replay saved))["findings"]
      id = first["id"]
      agent(["review", "--confirm", id, "--reason", "Reproduced with public input"])
      collect("review", answer([]), "omitted")
      agent(~w(review --replay omitted))
      assert [%{"finding_status" => "confirmed"}] = climb()["gaps"]
      agent(["review", "--resolve", id, "--reason", "Regression test passed"])
      assert climb()["gaps"] == []
      File.write!("README.md", "Changed")
      assert [%{"status" => "unknown"}] = climb()["checks"]
      assert_raise Mix.Error, ~r/stale/, fn -> agent(["review", "--confirm", id]) end
      collect("review", answer([%{item | "quote" => "Changed"}]), "changed")
      agent(~w(review --replay changed))
      assert [%{"finding_id" => ^id, "finding_status" => "unverified"}] = climb()["gaps"]
      File.rm!(Evidence.llm("review"))
      assert [%{"status" => "unknown"}] = climb()["checks"]
    end)
  end

  test "a fix that made the review stale can still resolve or dismiss its findings", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      code = finding("lib/review_fixture.ex", "def public(), do: :ok")
      collect("review", answer([finding("README.md", "Public example"), code]))
      [fixed, kept] = agent(~w(review --replay saved))["findings"]
      File.write!("README.md", "Fixed example")
      assert [%{"status" => "unknown"}] = climb()["checks"]

      for args <- [["--confirm", fixed["id"]], ["--resolve", kept["id"]]] do
        assert_raise Mix.Error, fn -> agent(["review" | args] ++ ["--reason", "Checked"]) end
      end

      assert agent(["review", "--resolve", fixed["id"], "--reason", "Example now runs"])[
               "finding"
             ] ==
               Map.merge(fixed, %{
                 "status" => "resolved",
                 "verified" => true,
                 "confirmation" => "Example now runs",
                 "reason" => "Example now runs"
               })

      dismissed = agent(["review", "--dismiss", kept["id"], "--reason", "Intended API"])
      assert dismissed["finding"]["status"] == "dismissed"
      assert [%{"status" => "unknown"}] = climb()["checks"]
    end)
  end

  test "a new answer cannot restore an omitted finding with a stale citation", %{tmp_dir: dir} do
    project(dir, fn ->
      collect("review", answer([finding("README.md", "Public example")]))
      [item] = agent(~w(review --replay saved))["findings"]
      File.write!("README.md", "Different example")
      collect("review", answer([]), "fresh")
      agent(~w(review --replay fresh))
      assert [%{"status" => "unknown"} = gap] = climb()["gaps"]
      refute gap["finding_id"]

      assert_raise Mix.Error, ~r/stale citation/, fn ->
        agent(["review", "--confirm", item["id"], "--reason", "Old text"])
      end

      agent(["review", "--dismiss", item["id"], "--reason", "The old example was removed"])
      assert climb()["gaps"] == []
    end)
  end

  test "line moves keep the decision but new supporting evidence requires review", %{tmp_dir: dir} do
    project(dir, fn ->
      item = finding("README.md", "Public example")
      collect("review", answer([item]))
      [first] = agent(~w(review --replay saved))["findings"]
      id = first["id"]
      agent(["review", "--dismiss", id, "--reason", "Example tested"])
      File.write!("README.md", "Title\nPublic example")
      moved = %{item | "line" => 2}
      collect("review", answer([moved]), "moved")

      assert [%{"id" => ^id, "status" => "dismissed"}] =
               agent(~w(review --replay moved))["findings"]

      collect("review", answer([%{moved | "rationale" => "New evidence"}]), "new")

      assert [%{"id" => ^id, "status" => "unverified"}] =
               agent(~w(review --replay new))["findings"]

      assert [%{"finding_id" => ^id, "line" => 2}] = climb()["gaps"]
      collect("review", answer([moved, %{item | "quote" => "Title"}]), "both")
      agent(~w(review --replay both))
      assert [%{"finding_id" => ^id}, %{"finding_id" => other}] = climb()["gaps"]
      refute other == id
      File.write!(Evidence.findings(), ~s({"review":[{}]}))
      assert [%{"status" => "unknown"}] = climb()["checks"]
    end)
  end

  test "a partial review keeps each lead, never passes and permits independent verification", %{
    tmp_dir: dir
  } do
    project(dir, fn ->
      File.write!(
        ".plumbline.exs",
        ~S([llm: [targets: ["jido_usability", "review", "jido_docs"]]])
      )

      a = finding("README.md", "Public example")
      b = %{a | "claim" => "Incorrect return value"}
      collect("review", %{answer([a, a]) | "complete" => false})
      collect("jido_docs", %{answer([b]) | "complete" => false}, "docs")
      refute agent(~w(review --replay saved))["complete"]
      [item] = agent(~w(jido_docs --replay docs))["findings"]
      id = item["id"]
      report = climb()
      assert report["passed"]
      assert Enum.map(report["checks"], & &1["status"]) == ~w(unknown unknown unknown)
      assert [one, two, _, _, _] = report["gaps"]
      assert one["claim"] == a["claim"]
      assert two["finding_id"] == id
      assert two["quote"] == b["quote"]
      assert two["rationale"] == b["rationale"]
      assert two["verify"] == ~w(mix test)
      assert two["finding_status"] == "unverified"
      refute two["prompt"] =~ b["verify"]
      assert two["prompt"] =~ "--confirm"
      assert_raise Mix.Error, ~r/reason/, fn -> agent(["jido_docs", "--confirm", id]) end

      reason = "The provider lookup returned an error tuple"
      agent(["jido_docs", "--confirm", id, "--reason", reason])
      assert [%{"finding_id" => ^id, "confirmation" => ^reason}] = climb(~w(--limit 1))["gaps"]
      assert climb() == climb(["--fresh"])

      assert [%{"id" => ^id, "status" => "confirmed"}] =
               agent(~w(jido_docs --replay docs))["findings"]

      agent(["review", "--dismiss", one["finding_id"], "--reason", "The example works"])
      assert [_, _, %{"next_step" => step}, _] = climb()["gaps"]
      assert step =~ "missing context"

      File.write!("README.md", "Corrected return value")
      assert_raise Mix.Error, ~r/reason/, fn -> agent(["jido_docs", "--resolve", id]) end
      fixed = agent(["jido_docs", "--resolve", id, "--reason", "The corrected example passes"])
      assert fixed["finding"]["status"] == "resolved"
      assert fixed["finding"]["confirmation"] == reason
      assert_raise Mix.Error, ~r/stale/, fn -> agent(~w(jido_docs --replay docs)) end
      assert [%{"status" => "unknown"}] = climb(~w(--only llm.jido_docs.findings))["checks"]
      refute Enum.any?(climb()["gaps"], & &1["finding_id"])
    end)
  end

  test "a required failure precedes a confirmed review and the selected test comes from the project",
       %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", ~S([:compile, :jido_llm]))
      File.mkdir_p!("#{@root}/jido_accuracy")
      File.mkdir_p!("test/plumbline/specs")
      File.mkdir_p!("test/plumbline/features")
      File.write!("test/plumbline/specs/example.md", "Rule")
      File.write!("test/plumbline/features/example.feature", "Feature: Example")
      File.write!("test/example_test.exs", "Example")

      File.write!(
        "#{@root}/jido_accuracy/context.json",
        ~S(["README.md", "test/plumbline/specs/example.md", "test/plumbline/features/example.feature", "test/example_test.exs"])
      )

      collect("jido_accuracy", answer([finding("README.md", "Public example")]))
      [item] = agent(~w(jido_accuracy --replay saved))["findings"]
      agent(["jido_accuracy", "--confirm", item["id"], "--reason", "Failed the example test"])

      output =
        capture_io(fn ->
          Task.report(fn _, _, _ -> {"failed", 1} end,
            mode: :climb,
            agent: true,
            limit: 2
          )
        end)

      assert [%{"fact" => "compile"}, %{"finding_status" => "confirmed"} = gap] =
               JSON.decode!(output)["gaps"]

      assert gap["verify"] == ~w(mix test test/example_test.exs)
      assert gap["prompt"] =~ "exact documented value"
      refute gap["prompt"] =~ item["verify"]
    end)
  end

  test "context is bounded and excludes hidden acceptance tests", %{tmp_dir: dir} do
    project(dir, fn ->
      file = "#{@root}/review/context.json"
      File.mkdir_p!("guides")
      File.mkdir_p!("checks")
      File.mkdir_p!("test/plumbline/checks")

      paths =
        ~w(guides/demo.livemd test/public_test.exs checks/export.exs test/plumbline/checks/docs.exs)

      for path <- paths, do: File.write!(path, "Public example")
      File.write!(file, JSON.encode!(paths))
      File.write!("#{@root}/review/context.exs", inspect(paths))
      assert_raise Mix.Error, ~r/one context file/, fn -> agent(["review"]) end
      File.rm!("#{@root}/review/context.exs")
      assert agent(["review"])["message"] =~ "--- guides/demo.livemd"
      collect("review", answer([]))
      agent(~w(review --replay saved))
      assert climb()["gaps"] == []
      File.write!("test/plumbline/checks/docs.exs", "Changed")
      assert [%{"status" => "unknown"}] = climb()["checks"]
      File.write!(file, inspect(["#{@root}/review/acceptance_test.exs"]))
      assert_raise Mix.Error, ~r/public project paths/, fn -> agent(["review"]) end
      File.write!(file, inspect(paths))
      File.write!("guides/demo.livemd", String.duplicate("x", 131_073))
      assert_raise Mix.Error, ~r/128 KiB/, fn -> agent(["review"]) end
    end)
  end

  test "live reviews require an explicit new directory before collection", %{tmp_dir: dir} do
    project(dir, fn ->
      for provider <- ["amp", "claude"] do
        assert_raise Mix.Error, ~r/--live NEW_DIR/, fn ->
          Llm.review_all([provider: provider], fn _, _ -> flunk("unexpected provider call") end)
        end

        assert_raise Mix.Error, ~r/--live NEW_DIR/, fn ->
          Llm.run(["jido_docs", "--provider", provider])
        end
      end

      assert_raise Mix.Error, ~r/--live NEW_DIR/, fn ->
        Llm.run(["--all", "--provider", "amp", "--live", " "])
      end

      refute File.exists?(Evidence.directory())
    end)
  end

  test "climb can add saved reviews once without changing the project standard", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", "[:jido]")
      assert_raise Mix.Error, ~r/Unknown selector/, fn -> climb(~w(--only llm)) end
      assert_raise Mix.Error, fn -> Task.run(["--with-llm"]) end

      collect("jido_docs", answer([finding("README.md", "Public example")]))
      [item] = agent(~w(jido_docs --replay saved))["findings"]
      report = climb(~w(--with-llm --only llm --compact --limit 1))
      assert report["passed"]

      assert report["breakdown"]["reviews"] == %{
               "total" => 11,
               "unknown" => 10,
               "drift" => 1,
               "met" => 0,
               "skipped" => 0
             }

      assert [gap] = report["gaps"]
      assert gap["finding_id"] == item["id"]
      assert gap["review"] == true
      assert report["summary"]["total"] == 0
      assert File.read!(".plumbline.exs") == "[:jido]"

      File.write!(".plumbline.exs", ~S([docs: [llm: [targets: ["jido_docs"]]]]))
      assert length(climb()["checks"]) == 1
      full = climb(~w(--with-llm --fresh))
      assert length(full["checks"]) == 11
      assert hd(full["checks"])["id"] == "project.docs.llm.jido_docs.findings"
      assert climb(~w(--with-llm)) == full
      assert length(climb()["checks"]) == 1
      File.write!(".plumbline.exs", "[:jido_llm]")
      assert climb(~w(--with-llm)) == climb()
    end)
  end

  test "one batch runs three sessions and replay never calls the provider", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", "[:jido_llm]")
      text = capture_io(fn -> Task.run(["--no-progress"]) end)
      assert text =~ "11 informational reviews"
      refute text =~ "0/0 checks"
      before = climb(["--compact"])

      assert before["breakdown"]["reviews"] == %{
               "total" => 11,
               "unknown" => 11,
               "met" => 0,
               "drift" => 0,
               "skipped" => 0
             }

      refute Map.has_key?(before["breakdown"], "goals")

      invoke = fn "amp-default", text ->
        [group | _] = String.split(text, "\n")
        send(self(), {:review, group})
        names = Map.fetch!(Map.new(JidoLLM.groups()), group)
        reviews = Map.new(names, &{&1, answer([])})
        {JSON.encode!(%{is_error: false, result: JSON.encode!(%{reviews: reviews})}), 0}
      end

      {result, _} =
        with_io(:stderr, fn -> Llm.review_all([provider: "amp", live: "batch"], invoke) end)

      for {name, _} <- JidoLLM.groups(), do: assert_received({:review, ^name})
      refute_received {:review, _}
      assert length(result.groups) == 3
      assert Enum.map(result.groups, &map_size(&1.reviews)) == [4, 4, 3]
      {replay, _} = with_io(:stderr, fn -> agent(["--all", "--replay", result.directory]) end)
      assert length(replay["groups"]) == 3
      assert climb(["--compact"])["breakdown"]["reviews"]["met"] == 11
      assert_raise Mix.Error, fn -> Llm.run(~w(--all)) end
      assert_raise Mix.Error, fn -> Llm.run(~w(--all --provider fake)) end
      assert_raise Mix.Error, fn -> Llm.run(~w(--all --replay missing --provider amp)) end

      assert_raise Mix.Error, fn ->
        Llm.run(["--all", "--live", result.directory, "--provider", "amp"])
      end
    end)
  end

  test "a failed batch member becomes unknown without losing the other groups", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", "[:jido_llm]")
      reviews = Map.new(JidoLLM.questions(), fn {name, _} -> {name, answer([])} end)
      collect("jido_design", %{"reviews" => reviews})
      agent(~w(jido_design --replay saved))

      {result, _} =
        with_io(:stderr, fn ->
          Llm.review_all([provider: "amp", live: "batch"], fn "amp-default", prompt ->
            if String.starts_with?(prompt, "jido_design") do
              {"", 1}
            else
              {JSON.encode!(%{is_error: false, result: JSON.encode!(%{reviews: reviews})}), 0}
            end
          end)
        end)

      assert [%{reviews: _}, %{error: true}, %{reviews: _}] = result.groups
      assert [%{"review_name" => "jido_design"}] = climb()["gaps"]

      {output, _} =
        with_io(:stderr, fn ->
          capture_io(fn ->
            assert catch_exit(Llm.run(["--all", "--replay", result.directory])) == {:shutdown, 1}
          end)
        end)

      assert output =~ "Incomplete review"

      assert climb(["--compact"])["breakdown"]["reviews"]["unknown"] == 4
    end)
  end

  test "related API claims share a recommendation but retain their evidence", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", ~S([llm: [targets: ["jido_docs", "jido_accuracy"]]]))

      a = %{
        finding("README.md", "Public example")
        | "claim" => "Check Sample.get/1 in the example"
      }

      b = %{a | "claim" => "Sample.get/1 returns a tuple"}

      for {name, item} <- [{"jido_docs", a}, {"jido_accuracy", b}] do
        collect(name, answer([item]), name)
        agent([name, "--replay", name])
      end

      assert [gap] = climb()["gaps"]
      assert [related] = gap["related"]
      assert related["claim"] == b["claim"]
      assert related["finding_id"] != gap["finding_id"]

      for flags <- [[], ["--fresh"]] do
        assert capture_io(fn -> Climb.run(["--no-progress" | flags]) end) =~ related["finding_id"]
      end

      assert [^gap] = climb(~w(--limit 1))["gaps"]
      agent(["jido_docs", "--dismiss", gap["finding_id"], "--reason", "The example passes"])
      assert hd(climb()["gaps"])["finding_id"] == related["finding_id"]
    end)
  end

  test "three grouped inputs supply eleven independent reviews and one request per missing group",
       %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", "[:jido_llm]")
      File.mkdir_p!("#{@root}/jido_maintainability")
      File.write!("#{@root}/jido_maintainability/context.json", ~S(["lib/review_fixture.ex"]))
      missing = climb()
      assert length(missing["checks"]) == 11

      assert Enum.map(missing["gaps"], & &1["review_name"]) ==
               ~w(jido_consumer jido_design jido_correctness)

      for gap <- missing["gaps"] do
        assert gap["review"] == true
        assert gap["verify"] == []
      end

      for {group, names} <- JidoLLM.groups() do
        assert group in String.split(capture_io(fn -> Llm.run(["--list"]) end))
        text = agent([group])["message"]
        assert length(Regex.scan(~r/--- lib\/review_fixture.ex ---/, text)) == 1
        for name <- names, do: assert(text =~ name)
        collect(group, %{"reviews" => Map.new(names, &{&1, answer([])})}, group)
        assert map_size(agent([group, "--replay", group])["reviews"]) == length(names)
        if group == "jido_design", do: refute(text =~ "usage-rules.md")

        assert length(Config.standard!("project", llm: [targets: [group]]).checks) ==
                 length(names)
      end

      assert climb()["gaps"] == []

      assert_raise Mix.Error, ~r/individual question/, fn ->
        agent(~w(jido_design --confirm ABC))
      end

      File.write!("usage-rules.md", "New constraints")

      assert [%{"review_name" => "jido_consumer"}, %{"review_name" => "jido_correctness"}] =
               climb()["gaps"]

      assert_raise Mix.Error, ~r/stale/, fn -> agent(~w(jido_consumer --replay jido_consumer)) end
      statuses = Map.new(climb()["checks"], &{&1["fact"], &1["status"]})
      assert statuses["llm.jido_unused.findings"] == "met"
      assert statuses["llm.jido_test_quality.findings"] == "unknown"
    end)
  end

  test "a member remains bound to a cited file from another question", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", ~S([llm: [targets: ["jido_unused"]]]))
      item = finding("README.md", "Public example")
      collect("jido_correctness", %{"reviews" => %{"jido_unused" => answer([item])}})
      agent(~w(jido_correctness --replay saved))
      assert [%{"status" => "drift"}] = climb()["checks"]
      File.write!("README.md", "Public example\nNew content")
      assert [%{"status" => "unknown"}] = climb()["checks"]
    end)
  end

  test "a missing or invalid sibling cannot pass or erase valid partial leads", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!(".plumbline.exs", ~S([llm: [targets: ["jido_consumer"]]]))
      item = finding("README.md", "Public example")
      partial = %{answer([item]) | "complete" => false}

      replies = %{
        "jido_docs" => answer([]),
        "jido_usability" => partial,
        "jido_discoverability" => answer([item]),
        "jido_accuracy" => answer([])
      }

      collect("jido_consumer", %{"reviews" => replies})
      agent(~w(jido_consumer --replay saved))
      assert [lead, request] = climb()["gaps"]
      assert request["review_name"] == "jido_consumer"
      assert lead["verification"] == "test"
      assert Enum.map(climb()["checks"], & &1["status"]) == ~w(unknown drift met met)

      changed =
        replies
        |> Map.delete("jido_accuracy")
        |> Map.put("jido_docs", answer([%{item | "quote" => "wrong"}]))

      collect("jido_consumer", %{"reviews" => changed}, "changed")
      result = agent(~w(jido_consumer --replay changed))["reviews"]
      refute result["jido_accuracy"]["complete"]
      refute result["jido_docs"]["complete"]
      assert Enum.map(climb()["checks"], & &1["status"]) == ~w(unknown drift unknown unknown)
      assert [^lead] = climb(~w(--limit 1))["gaps"]
      assert [%{"fact" => "llm.jido_discoverability.findings"}] = lead["related"]

      [other] = result["jido_discoverability"]["findings"]

      agent([
        "jido_discoverability",
        "--confirm",
        other["id"],
        "--reason",
        "Reader could not find the API"
      ])

      assert [%{"verification" => "human", "finding_status" => "confirmed", "verify" => []}, _] =
               climb()["gaps"]

      human = capture_io(fn -> Climb.run(["--no-progress"]) end)
      assert human =~ "Human review required"
      assert human =~ "Independent check"
      assert human =~ "Reader could not find the API"
      refute human =~ "Verify with mix plumbline.llm"
      assert climb() == climb(["--fresh"])

      assert_raise Mix.Error, ~r/reviews object/, fn ->
        collect("jido_consumer", answer([]), "malformed")
        agent(~w(jido_consumer --replay malformed))
      end
    end)
  end

  test "Amp preserves Unicode source lines and replays offline", %{tmp_dir: dir} do
    project(dir, fn ->
      File.write!("README.md", "✅ Works\r\n第二行")
      target = Trials.target!("review")
      assert Question.prompts(target, [])["model"] == "sonnet"
      assert_raise ArgumentError, fn -> Question.prompts(target, provider: "other") end

      assert_raise ArgumentError, fn ->
        Question.prompts(target, provider: "amp", model: "sonnet")
      end

      prompts = Question.prompts(target, provider: "amp")
      assert prompts["question"] =~ "1 ✅ Works\n2 第二行"
      text = JSON.encode!(answer([]))

      events = [
        %{
          type: "system",
          subtype: "init",
          agent_mode: "example",
          tools: [],
          mcp_servers: [],
          subagents: []
        },
        %{type: "user"},
        %{
          type: "assistant",
          message: %{
            stop_reason: "end_turn",
            content: [%{type: "text", text: text}],
            usage: %{input_tokens: 2}
          }
        },
        %{type: "result", subtype: "success", num_turns: 1, is_error: false, result: text}
      ]

      stream = Enum.map_join(events, "\n", &JSON.encode!(Map.put(&1, :session_id, "id")))
      assert Trials.amp_result(String.replace(stream, ~s("tools":[]), ~s("tools":[1]))) == ""
      assert Trials.amp_result(String.replace(stream, "end_turn", "max_tokens")) == ""
      assert Trials.amp_result(stream <> "\n{}") == ""
      Trials.collect(prompts, "saved", fn "amp-default", _ -> {Trials.amp_result(stream), 0} end)
      row = JSON.decode!(File.read!("saved/01.json"))
      assert row["usage"]["input_tokens"] == 2
      assert row["agent_mode"] == "example"
      assert agent(["review", "--replay", "saved"])["complete"]
      assert hd(climb()["checks"])["status"] == "met"
    end)
  end

  test "Harness delivers a Unicode prompt larger than its launch packet" do
    {:ok, _} = Application.ensure_all_started(:jido_harness)
    prompt = String.duplicate("✅", 30_000)

    assert {^prompt, 0} =
             Trials.run(%{executable: "cat", argv: [], runtime_timeout_ms: 5000}, prompt)
  end

  # Shapes recorded from Process.replay/2 for `cat` on the pinned Harness and on Harness 3.
  test "Harness output reads process events and Harness 3 Signals" do
    bytes = "héllo" <> <<255, 0>>

    event =
      &ProcessEvent.new!(
        process_id: "p",
        sequence: 1,
        timestamp: "t",
        type: &1,
        data: &2
      )

    events = [
      event.(:started, %{"os_pid" => 1}),
      event.(:stdout, "héllo"),
      event.(:stderr, "warning"),
      event.(:stdout, <<255, 0>>),
      event.(:exited, %{"exit_status" => 0, "reason" => ":normal"})
    ]

    signal = fn kind, payload ->
      %{type: "jido.harness.#{kind}", data: %{"payload" => payload, "sequence" => 1}}
    end

    signals = [
      signal.("process.started", %{"data" => %{"os_pid" => 1}}),
      signal.("process.stdout", %{"data" => "héllo", "stream" => "stdout"}),
      signal.("process.stderr", %{"data" => "warning", "stream" => "stderr"}),
      signal.("process.stdout", %{"data" => %{"data" => "/wA=", "encoding" => "base64"}}),
      signal.("process.exited", %{"data" => %{"exit_status" => 0, "reason" => ":normal"}})
    ]

    gaps = [
      event.(:replay_gap, nil),
      signal.("replay.gap", %{"from" => 2, "to" => 3, "reason" => "expired_sequence"})
    ]

    for {replay, gap} <- Enum.zip([events, signals], gaps) do
      assert Trials.stdout(replay, :exited) == {:ok, bytes}
      assert Trials.stdout(replay, :failed) == :error
      assert Trials.stdout(Enum.drop(replay, -1), :exited) == :error
      assert Trials.stdout(List.insert_at(replay, 1, gap), :exited) == :error
    end
  end

  defp project(dir, run) do
    File.write!(Path.join(dir, "mix.exs"), """
    defmodule ReviewFixture.MixProject do
      use Mix.Project
      def project, do: [app: :review_fixture, version: "0.1.0"]
    end
    """)

    Mix.Project.in_project(:review_fixture, dir, [build_path: Path.join(dir, "build")], fn _ ->
      File.mkdir_p!("#{@root}/review")
      File.mkdir_p!("lib")
      File.write!("lib/review_fixture.ex", "def public(), do: :ok")
      File.write!("README.md", "Public example")
      File.write!("usage-rules.md", "secret")
      File.write!("#{@root}/review/question.md", "Is this clear?")
      File.write!(".plumbline.exs", "[:llm]")
      run.()
    end)
  end

  defp collect(name, answer, dir \\ "saved") do
    prompts = Question.prompts(Trials.target!(name), model: "offline", trials: 2)

    Trials.collect(prompts, dir, fn "offline", text ->
      assert text == prompts["question"]
      {JSON.encode!(%{is_error: false, result: JSON.encode!(answer)}), 0}
    end)
  end

  defp finding(file, quote) do
    %{
      "file" => file,
      "line" => 1,
      "quote" => quote,
      "claim" => "An apparent gap",
      "rationale" => "No example refers to this function",
      "verify" => "delete everything"
    }
  end

  defp answer(items), do: %{"complete" => true, "summary" => "Reviewed", "findings" => items}
  defp agent(args), do: capture_io(fn -> Llm.run(["--agent" | args]) end) |> JSON.decode!()

  defp climb(args \\ []),
    do: capture_io(fn -> Climb.run(["--no-progress", "--agent" | args]) end) |> JSON.decode!()
end
