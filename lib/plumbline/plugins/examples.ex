defmodule Plumbline.Plugins.Examples do
  @moduledoc false
  alias Plumbline.Plugins.TestSuite

  @doc "Require test results for each numbered lesson and its mirrored test files."
  @spec checks(keyword()) :: [Plumbline.Check.t()]
  def checks(opts) do
    Keyword.validate!(opts, [])

    case lessons() do
      [] -> raise ArgumentError, "expected numbered lessons under examples/"
      checks -> checks
    end
  end

  @doc "Return one check per numbered lesson present in the package."
  @spec lessons() :: [Plumbline.Check.t()]
  def lessons do
    for dir <- Path.wildcard("examples/[0-9][0-9]_*/[0-9][0-9]_[0-9][0-9]_*"),
        File.dir?(dir) do
      files =
        for root <- [dir, "test/" <> dir],
            path <- Path.wildcard(root <> "/**/*_test.exs"),
            do: path

      id = dir |> Path.basename() |> String.replace(~r/[^\w-]/, "_")

      TestSuite.select("examples.lesson_#{id}", %{
        min: 1,
        tags: %{},
        lesson: dir,
        files: files,
        include: ["example"]
      })
    end
  end
end
