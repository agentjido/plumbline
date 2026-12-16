defmodule Plumbline.TestEvents do
  @moduledoc "Emit a compact record for each selected ExUnit test in a child VM."
  use GenServer

  @impl true
  def init(_), do: {:ok, nil}

  @impl true
  def handle_cast({:test_finished, %{state: {:excluded, _}}}, state), do: {:noreply, state}

  def handle_cast({:test_finished, test}, state) do
    tags = test.tags

    row = %{
      file: Path.relative_to_cwd(tags.file),
      line: tags.line,
      name: to_string(test.name),
      api_module: if(tags[:plumbline_api_module], do: inspect(tags.plumbline_api_module)),
      status: status(test.state),
      diff: api_diff(test.state),
      obligation: to_string(tags[:obligation]),
      load: tags[:load] == true,
      bench: tags[:bench] == true
    }

    IO.puts("PLUMBLINE_TEST " <> JSON.encode!(row))
    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  defp api_diff(
         {:failed,
          [
            {:error, %ExUnit.AssertionError{message: "Public API changed for " <> _ = message}, _}
            | _
          ]}
       ),
       do: message

  defp api_diff(_), do: nil

  defp status(nil), do: "pass"
  defp status({:skipped, _}), do: "skip"
  defp status(_), do: "fail"
end
