defmodule Plumbline.ObserverExampleTest do
  use ExUnit.Case
  alias Plumbline.{Assessment, Config, Project, Recommendation}

  test "the README and usage rules show the same working observer" do
    code = example("README.md")
    assert code == example("usage-rules.md")
    {[:plumbline_default, {plugin, read: reader}], _} = Code.eval_string(code)
    assert plugin == MyProject.Queue

    read = fn ->
      send(self(), :read)
      reader.()
    end

    standard = Project.standard!("demo", [{plugin, read: read}])
    refute_received :read
    result = Project.assess(standard: standard)
    assert_received :read
    refute_received :read
    assert Assessment.passed?(result)
    refute Assessment.met?(result)
    assert [%{actual: 12, status: :drift}, %{actual: 0, status: :met}] = result.results
    assert [gap] = Recommendation.gaps(result, standard, nil)
    assert gap["next_step"] =~ "workers"

    focused = Config.focus!(standard, "queue.retries")
    assert Assessment.met?(Project.assess(standard: focused))

    for reply <- [{:error, :offline}, {:ok, %{waiting: 0}}] do
      missing = Project.standard!("demo", [{plugin, read: fn -> reply end}])
      unknown = Project.assess(standard: missing)
      assert [%{status: :unknown}, %{status: :unknown}] = unknown.results

      for step <- Recommendation.gaps(unknown, missing, nil) do
        assert step["next_step"] =~ "Restore"
      end
    end
  end

  @tag :tmp_dir
  test "the README plugin loads from test/plumbline/checks", %{tmp_dir: dir} do
    readme = File.read!("README.md")
    [_, plugin] = Regex.run(~r/```elixir\n(defmodule MyProject\.Docs .*?)\n```/s, readme)
    [_, config] = Regex.run(~r/```elixir\n(Code\.require_file\(.*?)\n```/s, readme)
    File.mkdir_p!(Path.join(dir, "test/plumbline/checks"))
    File.write!(Path.join(dir, "test/plumbline/checks/docs.exs"), plugin)
    File.write!(Path.join(dir, ".plumbline.exs"), config)

    standard = File.cd!(dir, fn -> Config.load!(".plumbline.exs", nil) end)
    assert "docs" in Enum.map(standard.checks, & &1.fact)
  end

  defp example(path) do
    [_, code] = Regex.run(~r/```elixir\n(defmodule MyProject\.Queue .*?)\n```/s, File.read!(path))
    code
  end
end
