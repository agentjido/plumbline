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
      diff: if(is_nil(state), do: api_diff(test.state)),
      obligation: obligation(tags[:obligation], state),
      load: tags[:load] == true,
      bench: tags[:bench] == true
    }

    row =
      if state == :all do
        row |> validate_obligation(tags) |> scenario(tags[:scenario]) |> failure(test.state)
      else
        row
      end

    IO.puts("PLUMBLINE_TEST " <> JSON.encode!(row))
    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  defp validate_obligation(%{obligation: ""} = row, %{obligation: id}) when not is_nil(id),
    do: Map.put(row, :invalid_obligation, true)

  defp validate_obligation(row, _), do: row

  defp obligation([_ | _] = ids, _) do
    if Enum.all?(ids, &tag_id/1) and Enum.uniq(ids) == ids, do: ids, else: ""
  end

  defp obligation(id, _) when is_atom(id), do: to_string(id)
  defp obligation(id, _), do: tag_id(id) || ""

  defp tag_id(id) when is_binary(id) and id != "" do
    if String.valid?(id) and String.trim(id) == id, do: id
  end

  defp tag_id(_), do: nil

  # An invalid scenario must never satisfy a requirement with no named cases.
  defp scenario(row, nil), do: row

  defp scenario(row, id) do
    case tag_id(id) do
      nil -> Map.put(row, :invalid_scenario, true)
      valid -> Map.put(row, :scenario, valid)
    end
  end

  defp failure(row, {:failed, [_ | _] = errors}) do
    assertions = Enum.all?(errors, &match?({:error, %ExUnit.AssertionError{}, _}, &1))
    Map.put(row, :failure, if(assertions, do: "assertion", else: "exception"))
  end

  defp failure(row, {:invalid, _}), do: Map.put(row, :failure, "invalid")
  defp failure(%{status: "fail"} = row, _), do: Map.put(row, :failure, "exception")
  defp failure(row, _), do: row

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
