defmodule Plumbline.TestEvents do
  @moduledoc "Emit a compact record for each selected ExUnit test in a child VM."
  use GenServer

  defmodule All do
    @moduledoc "Include excluded cases so an agent can distinguish them from missing tests."
    use GenServer

    @impl true
    def init(_), do: {:ok, 0}

    @impl true
    def handle_cast({:test_finished, _} = event, count) do
      Plumbline.TestEvents.handle_cast(event, :all)
      {:noreply, count + 1}
    end

    def handle_cast({:suite_finished, _}, count) do
      IO.puts("PLUMBLINE_SUITE #{count}")
      {:noreply, count}
    end

    def handle_cast(_, count), do: {:noreply, count}
  end

  @impl true
  def init(_), do: {:ok, nil}

  @impl true
  def handle_cast({:test_finished, %{state: {:excluded, _}}}, nil), do: {:noreply, nil}

  def handle_cast({:test_finished, test}, state) do
    tags = test.tags

    row = %{
      id: "#{inspect(Map.get(test, :module))}.#{test.name}",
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
  defp status({:excluded, _}), do: "excluded"
  defp status({:skipped, _}), do: "skip"
  defp status({:invalid, _}), do: "unverified"
  defp status(_), do: "fail"
end
