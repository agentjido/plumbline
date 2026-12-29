defmodule Plumbline.Plugins.Mix.Test.Progress do
  @moduledoc false
  # ExUnit runs this formatter in the child VM. Its timer keeps reporting even
  # when one test takes minutes. Never log test names, tags or captured output.
  @interval 10_000
  defstruct []
  @type t :: %__MODULE__{}

  @spec init(keyword()) :: {:ok, map()}
  def init(_) do
    Process.send_after(self(), :tick, @interval)
    {:ok, %{started: now(), active: %{}, finished: 0, failed: 0}}
  end

  @spec handle_cast(term(), map()) :: {:noreply, map()}
  def handle_cast({:test_started, test}, state) do
    location = {now(), Path.relative_to_cwd(test.tags.file), test.tags.line}
    {:noreply, put_in(state.active[{test.module, test.name}], location)}
  end

  def handle_cast({:test_finished, test}, state) do
    active = Map.delete(state.active, {test.module, test.name})
    failed = if match?({:failed, _}, test.state), do: 1, else: 0
    ran = if match?({kind, _} when kind in [:excluded, :skipped], test.state), do: 0, else: 1

    {:noreply,
     %{state | active: active, finished: state.finished + ran, failed: state.failed + failed}}
  end

  def handle_cast(_, state), do: {:noreply, state}

  @spec handle_info(term(), map()) :: {:noreply, map()}
  def handle_info(:tick, state) do
    time = now()

    detail =
      case Enum.min(Map.values(state.active), fn -> nil end) do
        nil ->
          ""

        {start, file, line} ->
          " · #{inspect(file, limit: 1, printable_limit: 180)}:#{line} (#{time - start}s)"
      end

    IO.puts(
      "\nPLUMBLINE_PROGRESS ExUnit #{time - state.started}s · #{state.finished} finished · #{state.failed} failed#{detail}"
    )

    Process.send_after(self(), :tick, @interval)
    {:noreply, state}
  end

  def handle_info(_, state), do: {:noreply, state}
  defp now, do: System.monotonic_time(:second)

  @spec run(String.t(), [String.t()], keyword()) :: {binary(), non_neg_integer()}
  def run(bin, args, options),
    do: System.cmd(bin, args, Keyword.put(options, :into, %__MODULE__{}))

  defimpl Collectable do
    # Preserve the entire command output for evidence parsing. Keep only a
    # short partial line for progress so a huge final JSON record stays linear.
    def into(_) do
      {{[], ""},
       fn
         {chunks, tail}, {:cont, bytes} ->
           {[bytes | chunks], relay(tail <> bytes)}

         {chunks, _}, :done ->
           chunks |> Enum.reverse() |> IO.iodata_to_binary()

         _, :halt ->
           :ok
       end}
    end

    defp relay(bytes) do
      case :binary.split(bytes, "\n") do
        [tail] when byte_size(tail) < 1024 ->
          tail

        [_] ->
          ""

        [line, rest] ->
          print(line)
          relay(rest)
      end
    end

    defp print("PLUMBLINE_PROGRESS ExUnit " <> message) when byte_size(message) < 1024 do
      if String.valid?(message) and
           Regex.match?(
             ~r/\A\d+s · \d+ finished · \d+ failed(?: · "[^[:cntrl:]]+":\d+ \(\d+s\))?\z/u,
             message
           ),
         do: IO.puts(:stderr, "ExUnit " <> message)
    end

    defp print(_), do: :ok
  end
end
