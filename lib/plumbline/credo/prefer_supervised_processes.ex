# Adapted from LexCredo 0.5.0 UseStartSupervised. See test_calls.ex for the MIT notice.
defmodule Plumbline.Credo.PreferSupervisedProcesses do
  @moduledoc false
  use Credo.Check,
    category: :warning,
    base_priority: :normal,
    explanations: [check: "Tie process cleanup to the test supervisor."]

  alias Plumbline.Credo.TestCalls

  @impl true
  def run(%SourceFile{} = file, params) do
    meta = IssueMeta.for(file, params)

    TestCalls.scan(file, :all, fn mod, fun, line ->
      if direct_start?(mod, fun) do
        format_issue(meta,
          line_no: line,
          trigger: "#{mod}.#{fun}",
          message: "Use start_supervised!/1 with a child specification for automatic cleanup."
        )
      end
    end)
  end

  defp direct_start?(mod, fun) when mod in [:GenServer, :Agent, :Task],
    do: fun in [:start, :start_link]

  defp direct_start?(mod, :start_link), do: mod in [:Supervisor, :DynamicSupervisor]
  defp direct_start?(_, _), do: false
end
