defmodule Plumbline.Plugins.Mix.CompileTest do
  use ExUnit.Case, async: true

  alias Plumbline.{Assessment, Project}
  alias Plumbline.Plugins.Mix.Compile

  test "the compile plugin runs alone and keeps the compiler's failure details" do
    command = fn "mix", ["compile", "--warnings-as-errors"], opts ->
      assert opts[:stderr_to_stdout]
      assert opts[:env] == [{"MIX_ENV", to_string(Mix.env())}]
      {"warning: unused variable\n", 1}
    end

    assessment = Project.assess(plugins: [Compile], command: command, env: Mix.env())

    refute Assessment.passed?(assessment)

    assert [%{id: "project.compile", actual: 1, status: :drift, evidence: evidence}] =
             assessment.results

    assert evidence.command == ~w(mix compile --warnings-as-errors)
    assert evidence.output == "warning: unused variable"
  end
end
