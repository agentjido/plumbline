# Adapted from Covenant 0.2.0. See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Mutation.Collector do
  @moduledoc "Collect test identities and outcomes in the worker without exposing failure data."
  use GenServer

  @impl true
  def init(opts), do: {:ok, {Keyword.fetch!(opts, :plumbline_sink), []}}

  @impl true
  def handle_cast({:test_finished, test}, {sink, entries}),
    do: {:noreply, {sink, [entry(test) | entries]}}

  def handle_cast({:suite_finished, _}, {{pid, ref}, entries} = state) do
    send(pid, {ref, entries})
    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  @doc "Identify the test and distinguish a timeout from a real failure."
  @spec entry(ExUnit.Test.t()) :: {String.t(), map(), atom()}
  def entry(test) do
    mod = inspect(test.module)
    name = Atom.to_string(test.name)
    tags = test.tags

    test_data = %{
      "module" => mod,
      "name" => name,
      "file" => Path.relative_to_cwd(tags.file),
      "line" => tags.line,
      "obligations" => Enum.map(List.wrap(tags[:obligation]), &to_string/1),
      "mutation_blind" => tags[:mutation_blind] && to_string(tags[:mutation_blind])
    }

    {mod <> ":" <> name, test_data, outcome(test.state)}
  end

  defp outcome(nil), do: :passed
  defp outcome({:invalid, _}), do: :invalid

  defp outcome({:failed, [_ | _] = errors}) do
    if Enum.all?(errors, &match?({_, %ExUnit.TimeoutError{}, _}, &1)), do: :timeout, else: :failed
  end

  defp outcome(_), do: :incomplete
end
