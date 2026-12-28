Code.require_file("support/spec_climb/project.ex", __DIR__)
ExUnit.start()

defmodule TestHelper do
  @moduledoc false
  def credo(message, path, exit_code) do
    issue = %{
      check: "Credo.Check.Design.AliasUsage",
      filename: path,
      message: message,
      line_no: 17,
      column: 3
    }

    {JSON.encode!(%{issues: [issue]}), exit_code}
  end

  def row(outcome, tags \\ %{}) do
    %{
      module: "Fixture",
      name: "test example",
      file: "test/example_test.exs",
      line: 12,
      outcome: outcome,
      tags: tags,
      time_us: 2500
    }
  end

  def output({text, code}) do
    cases = [row(if(code == 0, do: :passed, else: :failed))]
    {text <> "\n" <> encode(cases), code}
  end

  def encode(cases),
    do: "PLUMBLINE_EXUNIT " <> JSON.encode!(%{total: length(cases), cases: cases})
end
