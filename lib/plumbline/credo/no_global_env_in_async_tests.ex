defmodule Plumbline.Credo.NoGlobalEnvInAsyncTests do
  @moduledoc false
  use Credo.Check,
    category: :warning,
    base_priority: :high,
    explanations: [check: "A global write can affect other tests before cleanup runs."]

  alias Plumbline.Credo.TestCalls

  @impl true
  def run(%SourceFile{} = file, params) do
    meta = IssueMeta.for(file, params)

    TestCalls.scan(file, :async, fn mod, fun, line ->
      if mod in [:Application, :System] and fun in [:put_env, :delete_env] do
        format_issue(meta,
          line_no: line,
          trigger: "#{mod}.#{fun}",
          message: "Run this case serially and restore the previous environment in on_exit."
        )
      end
    end)
  end
end
