# Adapted from LexCredo 0.5.0 NoProcessSleepInTests. See test_calls.ex for the MIT notice.
defmodule Plumbline.Credo.NoProcessSleepInTests do
  @moduledoc false
  use Credo.Check,
    category: :warning,
    base_priority: :high,
    explanations: [check: "Synchronize tests with a message or a monitor."]

  alias Plumbline.Credo.TestCalls

  @impl true
  def run(%SourceFile{} = file, params) do
    meta = IssueMeta.for(file, params)

    TestCalls.scan(file, :all, fn
      mod, :sleep, line when mod in [:Process, :timer] ->
        format_issue(meta,
          line_no: line,
          trigger: if(mod == :timer, do: ":timer.sleep", else: "Process.sleep"),
          message: "Wait for a specific message with assert_receive instead of sleeping."
        )

      :Process, :alive?, line ->
        format_issue(meta,
          line_no: line,
          trigger: "Process.alive?",
          message: "Use Process.monitor/1 and assert_receive to check for process exit."
        )

      _, _, _ ->
        nil
    end)
  end
end
