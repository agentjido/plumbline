defmodule Plumbline.TestProject do
  @moduledoc false
  alias Plumbline.Plugins.LLM.{Specs, Trials}

  def within(fun) do
    Trials.temporary(fn dir ->
      {:ok, ctx} = setup(%{tmp_dir: dir})
      old = System.get_env("ERL_LIBS")
      System.put_env("ERL_LIBS", ctx[:lib])

      try do
        File.cd!(ctx[:app], fun)
      after
        if old, do: System.put_env("ERL_LIBS", old), else: System.delete_env("ERL_LIBS")
      end
    end)
  end

  def setup(%{tmp_dir: dir}) do
    app = Path.join(dir, "app")

    for path <-
          ~w(lib guidance test/plumbline/features test/plumbline/specs test/plumbline/contracts/number),
        do: File.mkdir_p!(Path.join(app, path))

    put = fn path, data -> File.write!(Path.join(app, path), data) end

    put.(
      "mix.exs",
      "defmodule Tiny.MixProject do\n  use Mix.Project\n  def project, do: [app: :tiny, prune_code_paths: false, version: \"0.1.0\"]\nend\n"
    )

    put.(".plumbline.exs", "[:test, :behavior]\n")
    put.("lib/tiny.ex", "defmodule Tiny do\n  def value, do: 0\nend\n")
    put.("test/test_helper.exs", "ExUnit.start()\n")

    put.(
      "test/keep_test.exs",
      "defmodule KeepTest do\n use ExUnit.Case\n test \"keep\", do: assert(is_integer(Tiny.value()))\nend\n"
    )

    put.("test/plumbline/specs/number.md", "One")
    put.("guidance/dependencies.md", "Review numbers")

    put.(
      "test/plumbline/features/number.feature",
      "# plumbline-spec-sha256: #{Specs.sha("One")}\nFeature: Number\nScenario: One\nGiven a value\nWhen read\nThen one\n"
    )

    put.(
      "test/plumbline/contracts/number/01.exs",
      "defmodule ValueTest do\n use Plumbline.BehaviorCase\n scenario \"Number\", \"One\" do\n assert 1 == Tiny.value()\n end\nend\n"
    )

    lib = Path.join(dir, "beams")
    File.mkdir!(lib)
    File.ln_s!(Path.expand(Mix.Project.app_path()), Path.join(lib, "plumbline"))
    {:ok, app: app, lib: lib}
  end
end
