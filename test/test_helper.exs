Code.require_file("plumbline/test_project.ex", __DIR__)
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

  # Lynx prints Lean's notes from the test process. Keep them out of passing runs.
  # The device is linked to the test process and exits with it.
  def silence_io(_context) do
    {:ok, device} = StringIO.open("")
    Process.group_leader(self(), device)
    :ok
  end

  def encode(cases),
    do: "PLUMBLINE_EXUNIT " <> JSON.encode!(%{total: length(cases), cases: cases})
end
