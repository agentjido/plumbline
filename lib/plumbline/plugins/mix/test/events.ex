defmodule Plumbline.Plugins.Mix.Test.Events do
  @moduledoc false
  # ExUnit starts this formatter in the test VM. Emit a single complete suite.
  @prefix "PLUMBLINE_EXUNIT "
  @internal ~w(file line module test describe describe_line async registered test_type test_group
               describe_func parameters test_pid capture_log tmp_dir)a

  @doc "Enable case evidence alongside the regular ExUnit formatter."
  @spec args() :: [String.t()]
  def args, do: ["--formatter", inspect(__MODULE__), "--formatter", "ExUnit.CLIFormatter"]
  @doc "Start with no test events."
  @spec init(keyword()) :: {:ok, {0, []}}
  def init(_), do: {:ok, {0, []}}

  @doc "Count starts independently so a missing completion invalidates the report."
  @spec handle_cast(term(), {non_neg_integer(), [map()]}) ::
          {:noreply, {non_neg_integer(), [map()]}}
  def handle_cast({:test_started, _}, {count, rows}), do: {:noreply, {count + 1, rows}}

  def handle_cast({:test_finished, test}, {count, rows}),
    do: {:noreply, {count, [row(test) | rows]}}

  def handle_cast({:suite_finished, _}, {count, rows} = state) do
    cases = Enum.sort_by(rows, &{&1.file, &1.line, &1.name})
    IO.puts("\n" <> @prefix <> JSON.encode!(%{total: count, cases: cases}))
    {:noreply, state}
  end

  def handle_cast(_, state), do: {:noreply, state}

  @doc "Keep the case identity, user tags, outcome and duration."
  @spec row(map()) :: map()
  def row(test) do
    tags = test.tags
    params = Map.get(test, :parameters, %{})

    %{
      module: inspect(test.module),
      name: Atom.to_string(test.name),
      parameters: if(params != %{}, do: :erlang.phash2(params)),
      file: Path.relative_to_cwd(tags.file),
      line: tags.line,
      tags: labels(tags),
      outcome: outcome(test.state),
      time_us: test.time
    }
  end

  defp labels(tags) do
    for {name, value} <- Map.drop(tags, @internal),
        is_atom(value) or is_number(value) or is_binary(value),
        into: %{},
        do: {to_string(name), value}
  end

  defp outcome(nil), do: :passed
  defp outcome({:failed, _}), do: :failed
  defp outcome({:skipped, _}), do: :skipped
  defp outcome({:excluded, _}), do: :excluded
  defp outcome(_), do: :invalid

  @doc "Remove machine records from the human failure text."
  @spec clean(String.t()) :: String.t()
  def clean(output),
    do:
      String.replace(output, ~r/^PLUMBLINE_(EXUNIT|LINES|FILES|ISOLATION|PROGRESS) .*\R?/m, "")
      |> String.trim_trailing()

  @doc "Accept only one complete suite in which every case that ran has a distinct identity."
  @spec read(String.t()) :: {:ok, [map()]} | {:error, String.t()}
  def read(output) do
    with [json] <- for(@prefix <> json <- String.split(output, ~r/\R/), do: json),
         {:ok, %{"total" => total, "cases" => rows}} <- JSON.decode(json),
         true <- is_list(rows) and length(rows) == total and Enum.all?(rows, &valid?/1),
         # ExUnit reports excluded and skipped cases before it sets their parameters.
         ran = Enum.reject(rows, &(&1["outcome"] in ~w(excluded skipped))),
         true <- length(Enum.uniq_by(ran, &identity/1)) == length(ran) do
      {:ok, rows}
    else
      _ ->
        {:error,
         "Missing or incomplete ExUnit evidence. Check the test formatter and rerun the suite."}
    end
  end

  defp identity(row),
    do: {row["module"], row["name"], row["line"], row["file"], row["parameters"]}

  @doc false
  @spec valid?(term()) :: boolean()
  def valid?(%{
        "module" => mod,
        "name" => name,
        "file" => file,
        "line" => line,
        "tags" => tags,
        "outcome" => outcome
      }) do
    is_binary(mod) and is_binary(name) and is_binary(file) and is_integer(line) and
      line > 0 and is_map(tags) and outcome in ~w(passed failed skipped excluded invalid)
  end

  def valid?(_), do: false
end
