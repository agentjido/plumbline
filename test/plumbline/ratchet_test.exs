defmodule Plumbline.RatchetTest do
  use ExUnit.Case
  alias Mix.Tasks.Plumbline.Ratchet, as: Task
  alias Plumbline.{Config, Ratchet}
  alias Plumbline.Plugins.Mix.Test

  @moduletag :tmp_dir
  @path "test/plumbline/approvals/7.standard"

  # Mirror the task, which reads each side as JSON from a separate BEAM.
  defp snap(declarations, opts \\ []) do
    standard = Config.standard!("project", declarations)
    standard |> Ratchet.snapshot(opts) |> JSON.encode!() |> JSON.decode!()
  end

  defp verdict(base, head, approval \\ nil, versions \\ {"1.0.0", "1.0.0"}) do
    approval = approval && Ratchet.parse_approval(approval)
    {base_version, version} = versions

    Ratchet.verdict(Ratchet.compare(base, head), approval,
      approval_path: @path,
      base_version: base_version,
      version: version
    )
  end

  defp lesson_standard(dir, skip) do
    File.mkdir_p!(Path.join(dir, "examples/01_basics/01_01_hello"))
    File.cd!(dir, fn -> snap(examples: if(skip, do: [skip: skip], else: [])) end)
  end

  @skip %{"examples/01_basics/01_01_hello" => [on: [:windows], reason: "No shell on Windows"]}

  describe "coverage floor" do
    test "a raised floor passes without an approval" do
      result = verdict(snap([Test.coverage(90)]), snap([Test.coverage(92)]))
      assert result.passed
      assert result.findings == [{:tightened, "check project.coverage: min 90 -> min 92"}]
    end

    test "a lowered floor fails and names the approval file" do
      result = verdict(snap([Test.coverage(90)]), snap([Test.coverage(85)]))
      refute result.passed
      assert result.findings == [{:loosened, "check project.coverage: min 90 -> min 85"}]
      assert [problem] = result.problems
      assert problem =~ @path
    end

    test "a lowered floor passes with an approval that names it and a reason" do
      approval = """
      # Mike approves this by merging the pull request.
      reason: The parser rewrite lands in two pull requests.
      change: check project.coverage: min 90 -> min 85
      """

      assert verdict(snap([Test.coverage(90)]), snap([Test.coverage(85)]), approval).passed
    end

    test "an approval for another change or without a reason does not pass" do
      base = snap([Test.coverage(90)])
      head = snap([Test.coverage(85)])

      other = "reason: Flaky.\nchange: check project.coverage: min 90 -> min 80\n"
      result = verdict(base, head, other)
      refute result.passed

      assert "Not approved in #{@path}: check project.coverage: min 90 -> min 85" in result.problems

      assert "#{@path} approves a change this diff does not make: check project.coverage: min 90 -> min 80" in result.problems

      refute verdict(base, head, "change: check project.coverage: min 90 -> min 85\n").passed
    end

    test "removing a required check or making it a goal fails" do
      base = snap([:test, Test.coverage(90)])
      goal = %{Test.coverage(90) | required: false}

      assert verdict(base, snap([:test])).findings == [
               {:loosened, "check project.coverage removed"}
             ]

      assert [{:loosened, "check project.coverage became a goal"}] =
               verdict(base, snap([:test, goal])).findings
    end
  end

  describe "recorded exceptions" do
    test "an added lesson skip fails and a removed one passes", %{tmp_dir: dir} do
      plain = lesson_standard(dir, nil)
      skipped = lesson_standard(dir, @skip)
      text = "check project.examples.lesson_01_01_hello: skipped on windows"

      result = verdict(plain, skipped)
      refute result.passed
      assert result.findings == [{:loosened, text}]

      result = verdict(skipped, plain)
      assert result.passed

      assert result.findings == [
               {:tightened, "check project.examples.lesson_01_01_hello: runs on windows"}
             ]
    end

    test "an added coverage ignore fails and a removed one passes" do
      base = snap([Test.coverage(90)], ignores: %{coverage: []})
      head = snap([Test.coverage(90)], ignores: %{coverage: [MyApp.Generated, ~r/Proto/]})

      result = verdict(base, head)
      refute result.passed

      assert result.findings == [
               {:loosened, "ignore coverage MyApp.Generated added"},
               {:loosened, "ignore coverage ~r/Proto/ added"}
             ]

      assert verdict(head, base).passed
    end
  end

  describe "test suites" do
    defp suite(scenarios),
      do: snap(test_suite: [m: [file: "test/m_test.exs", scenarios: scenarios]])

    test "adding or raising a scenario passes and lowering one fails" do
      base = suite(%{"bounds" => 1})
      raised = suite(%{"bounds" => 2, "trend" => 1})
      assert verdict(base, raised).passed

      assert verdict(raised, base).findings == [
               {:loosened, ~s|check project.test_suite.m: scenario "bounds" 2 -> 1|},
               {:loosened, ~s|check project.test_suite.m: scenario "trend" removed|}
             ]
    end
  end

  describe "API contracts" do
    @cart {["@spec total(map()) :: integer()"], []}

    defp api(contracts, version \\ "1.0.0"),
      do: snap([:format], contracts: contracts, version: version)

    test "an added contract or declaration passes" do
      assert verdict(api(%{}), api(%{Cart => @cart})).passed

      wider = {["@spec count(map()) :: integer()" | elem(@cart, 0)], []}
      assert verdict(api(%{Cart => @cart}), api(%{Cart => wider})).passed
    end

    test "a breaking change needs an approval and a breaking version bump" do
      base = api(%{Cart => @cart})
      head = api(%{Cart => {[], []}})
      text = "contract Cart: - @spec total(map()) :: integer()"
      approval = "reason: Remove total/1 before 2.0.\nchange: #{text}\n"

      assert verdict(base, head).findings == [{:breaking, text}]
      refute verdict(base, head, approval).passed

      result = verdict(base, head, approval, {"1.4.0", "1.5.0"})

      assert ["A breaking API change needs a breaking version bump. Base 1.4.0, head 1.5.0."] ==
               result.problems

      assert verdict(base, head, approval, {"1.4.0", "2.0.0"}).passed
      assert verdict(base, head, approval, {"0.9.0", "0.10.0"}).passed
      assert verdict(base, head, approval, {"1.0.0-rc.3", "1.0.0-rc.4"}).passed
      refute verdict(base, head, approval, {"0.9.0", "0.9.1"}).passed
    end
  end

  describe "mix plumbline.ratchet" do
    setup %{tmp_dir: dir} do
      File.write!(Path.join(dir, "mix.exs"), """
      defmodule RatchetFixture.MixProject do
        use Mix.Project
        def project, do: [app: :ratchet_fixture, version: "0.1.0"]
      end
      """)

      git = fn args -> {_, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true) end
      git.(["init", "--quiet", "--initial-branch=main"])
      git.(["config", "user.email", "ratchet@example.com"])
      git.(["config", "user.name", "Ratchet"])
      git.(["config", "commit.gpgsign", "false"])
      git.(["config", "core.hooksPath", ".git/hooks"])
      %{git: git}
    end

    defp config(dir, source), do: File.write!(Path.join(dir, ".plumbline.exs"), source)

    defp commit(git) do
      git.(["add", "-A"])
      git.(["commit", "--quiet", "-m", "base"])
    end

    defp ratchet(dir, args) do
      Mix.shell(Mix.Shell.Process)

      try do
        File.cd!(dir, fn -> Task.check(args) end)
      after
        Mix.shell(Mix.Shell.IO)
      end
    end

    @floor ~s|[{:test, []}, Plumbline.Plugins.Mix.Test.coverage(FLOOR)]|

    test "compares the checkout with the base commit in separate BEAMs", %{tmp_dir: dir, git: git} do
      config(dir, String.replace(@floor, "FLOOR", "90"))
      commit(git)
      config(dir, String.replace(@floor, "FLOOR", "85"))

      refute ratchet(dir, base: "main", pr: 7).passed
      assert_received {:mix_shell, :info, ["  ↓ check project.coverage: min 90 -> min 85"]}

      File.mkdir_p!(Path.join(dir, "test/plumbline/approvals"))

      File.write!(Path.join(dir, @path), """
      reason: Coverage tooling moved; restore 90 in the next release.
      change: check project.coverage: min 90 -> min 85
      """)

      assert ratchet(dir, base: "main", pr: 7).passed
      assert_received {:mix_shell, :info, ["Ratchet passed"]}
    end

    test "a missing base fails closed", %{tmp_dir: dir, git: git} do
      config(dir, String.replace(@floor, "FLOOR", "90"))
      commit(git)

      assert_raise Mix.Error, ~r/Cannot read origin\/main/, fn ->
        ratchet(dir, base: "origin/main")
      end
    end

    test "an unreadable base standard fails closed", %{tmp_dir: dir, git: git} do
      config(dir, "[:no_such_check]")
      commit(git)
      config(dir, String.replace(@floor, "FLOOR", "90"))

      assert_raise Mix.Error, ~r/Cannot read the standard of base main/, fn ->
        ratchet(dir, base: "main")
      end
    end
  end
end
