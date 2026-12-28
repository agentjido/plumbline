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

    test "removing a check fails and snapshots from earlier versions remain comparable" do
      base = snap([:test, Test.coverage(90)])
      legacy = put_in(base, ["checks", "project.coverage", "required"], false)

      assert verdict(base, snap([:test])).findings == [
               {:loosened, "check project.coverage removed"}
             ]

      assert [{:loosened, "check project.coverage became informational"}] =
               verdict(base, legacy).findings

      assert verdict(legacy, base).findings == [
               {:tightened, "check project.coverage became required"}
             ]
    end
  end

  describe "recorded exceptions" do
    test "the test snapshot and the separate coverage read agree on exclusions", %{tmp_dir: dir} do
      File.cd!(dir, fn ->
        File.write!("mix.exs", """
        defmodule RatchetSnapshot.MixProject do
          use Mix.Project
          def project do
            [app: :ratchet_snapshot, version: "1.0.0-rc.4",
             test_coverage: [ignore_modules: [Generated, ~r/Proto/, Generated]]]
          end
        end
        """)

        File.write!(
          ".plumbline.exs",
          "if Mix.Project.config()[:app] == :ratchet_snapshot, do: [:jido]"
        )

        File.write!(".doctor.exs", ~s|%{ignore_modules: [Generated], ignore_paths: ["priv"]}|)

        assert :ok = Ratchet.dump("snapshot.json")
        assert :ok = Ratchet.dump_coverage("coverage.json")
        snapshot = JSON.decode!(File.read!("snapshot.json"))
        assert snapshot["version"] == "1.0.0-rc.4"
        assert snapshot["checks"]["project.coverage"]["required"]
        assert snapshot["ignores"]["doctor"] == [~s|"priv"|, "Generated"]
        assert snapshot["ignores"]["coverage"] == ["Generated", "~r/Proto/"]
        assert JSON.decode!(File.read!("coverage.json")) == snapshot["ignores"]["coverage"]
      end)
    end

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

    test "raising a suite minimum cannot mask the removal of a scenario" do
      base = suite(%{"bounds" => 1})
      raised = snap(test_suite: [m: [file: "test/m_test.exs", min: 2]])
      result = verdict(base, raised)
      refute result.passed

      assert result.findings == [
               {:tightened, "check project.test_suite.m: min 1 -> 2"},
               {:loosened, ~s|check project.test_suite.m: scenario "bounds" removed|}
             ]

      refute verdict(raised, base).passed
    end

    test "the first scenario minimum tightens a suite and removing the last loosens it" do
      plain = snap(test_suite: [m: [file: "test/m_test.exs"]])
      named = suite(%{"bounds" => 1})

      assert verdict(plain, named).findings == [
               {:tightened, ~s|check project.test_suite.m: scenario "bounds" added with min 1|}
             ]

      assert verdict(named, plain).findings == [
               {:loosened, ~s|check project.test_suite.m: scenario "bounds" removed|}
             ]
    end

    test "extending a single file selection compares the actual files" do
      one = snap(test_suite: [m: [file: "test/m_test.exs"]])
      two = snap(test_suite: [m: [files: ["test/m_test.exs", "test/n_test.exs"]]])

      assert verdict(one, two).findings == [
               {:tightened, "check project.test_suite.m: file test/n_test.exs added"}
             ]

      assert verdict(two, one).findings == [
               {:loosened, "check project.test_suite.m: file test/n_test.exs removed"}
             ]
    end

    test "inserting a Gherkin scenario moves another scenario without weakening it", %{
      tmp_dir: dir
    } do
      File.cd!(dir, fn ->
        scenario = """
        Scenario: Empty
          Given a cart
          When I remove all items
          Then the cart is empty
        """

        feature = fn body ->
          File.write!("cart.feature", "Feature: Cart\n" <> body)
          snap(behavior: [features: ["cart.feature"]])
        end

        base = feature.(scenario)
        added = feature.(String.replace(scenario, "Empty", "Cleared") <> scenario)

        assert verdict(base, added).findings == [
                 {:tightened, "check project.behavior.scenario_cart_cleared added"}
               ]

        refute verdict(added, base).passed
        assert verdict(base, feature.("\n" <> scenario)).findings == []
        refute verdict(base, feature.(String.replace(scenario, "is empty", "exists"))).passed
      end)
    end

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

    test "a multiline type needs an exact one-line approval and a breaking version bump" do
      type = "@type t() :: %Cart{\n  total: integer()\n}"
      base = api(%{Cart => {[type], []}})
      head = api(%{Cart => {[], []}})
      assert [{:breaking, change}] = Ratchet.compare(base, head)
      assert change == "contract Cart: - " <> JSON.encode!(type)
      refute String.contains?(change, "\n")
      approval = "reason: Drop legacy type.\nchange: #{change}\n"
      refute verdict(base, head, approval).passed
      assert verdict(base, head, approval, {"1.0.0", "2.0.0"}).passed
      wrong = String.replace(approval, "total", "count")
      refute verdict(base, head, wrong, {"1.0.0", "2.0.0"}).passed
    end

    test "an added contract or declaration passes" do
      assert verdict(api(%{}), api(%{Cart => @cart})).passed

      wider = {["@spec count(map()) :: integer()" | elem(@cart, 0)], []}
      assert verdict(api(%{Cart => @cart}), api(%{Cart => wider})).passed
    end

    test "making a contract internal needs a breaking bump but removing a deny rule only needs approval" do
      public = api(%{Cart => @cart})
      hidden = api(%{Cart => :internal})
      restricted = api(%{Cart => {elem(@cart, 0), [debug: 1]}})
      assert verdict(public, public).findings == []

      assert verdict(public, restricted).findings == [
               {:tightened, "contract Cart: deny debug/1 added"}
             ]

      assert verdict(restricted, public).findings == [
               {:loosened, "contract Cart: deny debug/1 removed"}
             ]

      approval = "reason: Allow diagnostics.\nchange: contract Cart: deny debug/1 removed"
      assert verdict(restricted, public, approval).passed

      approval = "reason: Make Cart private.\nchange: contract Cart became internal"
      refute verdict(public, hidden, approval, {"1.0.0-rc.3", nil}).passed
      refute verdict(public, hidden, approval, {"1.0.0-rc.3", "1.0.1"}).passed
      assert verdict(public, hidden, approval, {"1.0.0-rc.3", "1.0.0-rc.4"}).passed
      assert verdict(hidden, public).findings == [{:tightened, "contract Cart became public"}]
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

    test "only a later prerelease of the same new major qualifies for the prerelease exception" do
      before = api(%{Cart => @cart})
      after_change = api(%{})
      approval = "reason: Retire Cart.\nchange: contract Cart removed"
      base = "1.0.0-rc.3"

      for version <- ~w(1.0.0-rc.2 1.0.0-rc.3 1.0.0 1.0.1 1.1.0 1.1.0-rc.4) do
        refute verdict(before, after_change, approval, {base, version}).passed, version
      end

      for version <- ~w(1.0.0-rc.4 2.0.0-rc.1 2.0.0) do
        assert verdict(before, after_change, approval, {base, version}).passed, version
      end

      refute verdict(before, after_change, approval, {"1.2.0-rc.1", "1.2.0-rc.2"}).passed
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

    defp ratchet(dir, args), do: with_shell(dir, fn -> Task.check(args) end)

    defp with_shell(dir, run) do
      shell = Mix.shell()
      Mix.shell(Mix.Shell.Process)

      try do
        File.cd!(dir, run)
      after
        Mix.shell(shell)
      end
    end

    @floor ~s|[{:test, []}, Plumbline.Plugins.Mix.Test.coverage(FLOOR)]|

    test "the CLI reports the environment and rejects an unapproved default change", %{
      tmp_dir: dir,
      git: git
    } do
      File.mkdir_p!(Path.join(dir, "config"))
      path = Path.join(dir, "config/config.exs")
      File.write!(path, "import Config\nconfig :plumbline, default: :jido")
      commit(git)

      with_shell(dir, fn ->
        Task.run(["--help"])
        assert_received {:mix_shell, :info, ["Usage: mix plumbline.ratchet" <> help]}
        assert help =~ "test environment"
        assert_raise Mix.Error, ~r/Usage:/, fn -> Task.run([]) end
        assert :ok = Task.run(~w(--base main))
        assert_received {:mix_shell, :info, ["Ratchet passed"]}
        File.write!(path, "import Config\nconfig :plumbline, default: :plumbline_default")
        assert catch_exit(Task.run(~w(--base main))) == {:shutdown, 1}
        assert_received {:mix_shell, :info, ["  ↓ check project.coverage removed"]}
        assert_received {:mix_shell, :info, ["Ratchet failed"]}
      end)
    end

    test "each side loads its application default, including imported settings", %{
      tmp_dir: dir,
      git: git
    } do
      File.mkdir_p!(Path.join(dir, "config"))

      File.write!(
        Path.join(dir, "config/config.exs"),
        ~s|import Config\nimport_config "checks.exs"|
      )

      settings = Path.join(dir, "config/checks.exs")
      File.write!(settings, "import Config\nconfig :plumbline, default: :jido")
      commit(git)
      File.write!(settings, "import Config\nconfig :plumbline, default: :plumbline_default")
      commit(git)

      result = ratchet(dir, base: "HEAD^", head: "HEAD")
      refute result.passed
      assert {:loosened, "check project.coverage removed"} in result.findings

      config(dir, "[:jido]")
      assert ratchet(dir, base: "HEAD^").findings == []

      File.write!(settings, ~s|raise "unreadable config"|)

      assert_raise Mix.Error, ~r/Cannot read the standard of head/, fn ->
        ratchet(dir, base: "HEAD")
      end
    end

    test "a dev ratchet reads the dev standard and test-only coverage ignores", %{
      tmp_dir: dir,
      git: git
    } do
      env = Mix.env()
      previous = System.get_env("MIX_ENV")

      on_exit(fn ->
        Mix.env(env)
        if previous, do: System.put_env("MIX_ENV", previous), else: System.delete_env("MIX_ENV")
      end)

      Mix.env(:dev)
      System.put_env("MIX_ENV", "dev")

      config(dir, "if Mix.env() == :dev, do: [jido: [coverage: 95]], else: [:test]")
      commit(git)

      File.write!(Path.join(dir, "mix.exs"), """
      defmodule RatchetFixture.MixProject do
        use Mix.Project
        @ignored if Mix.env() == :test, do: [Generated], else: [DevOnly]
        def project, do: [app: :ratchet_fixture, version: "0.1.0", test_coverage: [ignore_modules: @ignored]]
      end
      """)

      config(dir, "if Mix.env() == :dev, do: [:jido], else: [:test]")
      result = ratchet(dir, base: "main")
      refute result.passed

      assert result.findings == [
               {:loosened, "check project.coverage: min 95 -> min 90"},
               {:loosened, "ignore coverage Generated added"}
             ]
    end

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

  test "spec promotion protects passing cases, parameters and the original standard" do
    alias Plumbline.Plugins.LLM.Verification

    row = %{
      "file" => "a.exs",
      "module" => "A",
      "name" => "old",
      "line" => 1,
      "parameters" => 7,
      "outcome" => "passed"
    }

    base = %{met: ["project.test"], standard: snap([:test]), cases: [row], suite: true}
    head = %{base | met: ["project.test", "target"]}
    assert [] == Verification.issues(base, head, "target", head)

    for cases <- [
          [],
          [%{row | "outcome" => "skipped"}],
          [%{row | "name" => "new"}],
          [%{row | "parameters" => 9}]
        ] do
      assert [%{lost_cases: [_]}] =
               Verification.issues(base, %{head | cases: cases}, "target", %{cases: []})
    end

    changed = %{head | standard: Map.put(base.standard, "checks", %{})}
    assert :standard_changed in Verification.issues(base, changed, "target", head)
  end
end
