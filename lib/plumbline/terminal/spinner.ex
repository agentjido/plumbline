defmodule Plumbline.Terminal.Spinner do
  @moduledoc "Refresh one terminal line while a check runs."

  @frames ~w(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  @clear "\r\e[2K"

  @doc "Disable animation when stdout is redirected or the terminal lacks cursor controls."
  @spec width() :: pos_integer() | nil
  def width do
    with {:ok, columns} <- :io.columns(),
         true <- System.get_env("TERM") != "dumb",
         true <- Keyword.get(:io.getopts(), :stdout, true) do
      columns
    else
      _ -> nil
    end
  end

  @doc "Run the check in the caller and stop the animation before returning its result."
  @spec run(pos_integer() | nil, String.t(), String.t(), (-> value)) :: value when value: term()
  def run(nil, _, _, check), do: check.()

  def run(columns, title, action, check) do
    label = String.pad_trailing(title, 15) <> action
    start = System.monotonic_time(:millisecond)
    task = Task.async(fn -> spin(columns, label, start, @frames) end)

    try do
      check.()
    after
      send(task.pid, :stop)
      Task.await(task)
      IO.write(@clear)
    end
  end

  defp spin(columns, label, start, [frame | rest]) do
    seconds = div(System.monotonic_time(:millisecond) - start, 1000)
    line = String.slice("  #{frame} #{label} · #{seconds}s", 0, columns - 1)
    IO.write([@clear, color(:cyan, line)])

    receive do
      :stop -> :ok
    after
      90 -> spin(columns, label, start, if(rest == [], do: @frames, else: rest))
    end
  end

  @doc "Color terminal output only when the user permits it."
  @spec color(atom(), String.t()) :: iodata()
  def color(style, text) do
    enabled = IO.ANSI.enabled?() and is_nil(System.get_env("NO_COLOR")) and width() != nil
    IO.ANSI.format([style, text], enabled)
  end
end
