defmodule Plumbline.Plugins.Mix.Doctor do
  @moduledoc "Measure public documentation and check typespecs in public and hidden modules."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command, Plugin, Runner}
  alias Plumbline.Plugins.{Findings, PackageScope}

  @fields ~w(module_docs function_docs specs struct_types exception_docs)
  @marker "PLUMBLINE_DOCTOR "

  @impl true
  def check do
    for field <- @fields, do: Check.new!(:required, "doctor." <> field, min: 100, unit: "percent")
  end

  @doc false
  def checks(opts), do: Findings.select!(__MODULE__, opts)

  @impl true
  def recommend(%{target: %{min: min}, evidence: %{findings: [first | _]}}),
    do: "#{first} Reach at least #{min}%."

  def recommend(_), do: nil

  @impl true
  def observe(keys, opts) do
    command = Command.mix(["run", "--no-start", "-e", "#{inspect(__MODULE__)}.report()"])
    [{_, run}] = Runner.run([{"doctor", command}], opts[:env], opts[:command])

    with 0 <- run.exit_code,
         [json] <- for(@marker <> data <- String.split(run.output, "\n"), do: data),
         {:ok, data} <- JSON.decode(json),
         true <- is_map(data) do
      keys |> Enum.map(&reading(&1, data[&1])) |> Plugin.combine()
    else
      _ ->
        Plugin.result(
          keys,
          {:error, run.error || "Check Doctor output. " <> String.slice(run.output, -600..-1//1)}
        )
    end
  end

  defp reading(key, [missed, total, lines])
       when is_integer(missed) and is_integer(total) and missed >= 0 and missed <= total and
              is_list(lines) do
    if Enum.all?(lines, &is_binary/1) do
      value = if total == 0, do: 100, else: (total - missed) * 100 / total
      Findings.reading(key, value, lines, %{source: "Doctor", missed: missed, total: total})
    else
      reading(key, nil)
    end
  end

  defp reading(key, _), do: Plugin.result([key], {:error, "Check Doctor output for #{key}."})

  # Use Doctor in the project's own VM so compiled modules and their docs agree.
  @doc false
  def report do
    config =
      if File.regular?(".doctor.exs"),
        do: elem(Code.eval_file(".doctor.exs"), 0),
        else: []

    modules =
      config
      |> Doctor.Config.new()
      |> Doctor.CLI.generate_module_report_list()
      |> PackageScope.select!(& &1.file)

    IO.puts(@marker <> JSON.encode!(measure(modules)))
  end

  @doc false
  def measure([]), do: Mix.raise("Doctor found no modules")

  def measure(modules) do
    {hidden, public} =
      modules |> Enum.sort_by(&{&1.file, &1.module}) |> Enum.split_with(&hidden?/1)

    for field <- @fields, into: %{} do
      scope = if field in ["specs", "struct_types"], do: public ++ hidden, else: public

      counts =
        for m <- scope,
            {missed, total, what} = count(field, m),
            do: {missed, total, "#{m.file} (#{m.module}) · Add #{missed} #{what}."}

      lines = for {missed, _, line} <- counts, missed > 0, do: line

      {"doctor." <> field,
       [Enum.sum_by(counts, &elem(&1, 0)), Enum.sum_by(counts, &elem(&1, 1)), lines]}
    end
  end

  # Doctor counts both a documented module and @moduledoc false as documented.
  defp hidden?(report) do
    module = Module.safe_concat([report.module])
    match?({:docs_v1, _, _, _, :hidden, _, _}, Code.fetch_docs(module))
  end

  defp count("function_docs", m), do: {m.missed_docs, m.functions, "@doc"}
  defp count("specs", m), do: {m.missed_specs, m.functions, "@spec"}

  defp count("struct_types", m),
    do: flag(m.has_struct_type_spec != :not_struct, m.has_struct_type_spec, "@type t()")

  defp count("exception_docs", m),
    do: flag(m.properties[:is_exception], m.has_module_doc, "exception @moduledoc")

  defp count("module_docs", m),
    do: flag(!m.is_protocol_implementation, m.has_module_doc, "@moduledoc")

  defp flag(true, present, kind), do: {if(present, do: 0, else: 1), 1, kind}
  defp flag(_, _, kind), do: {0, 0, kind}
end
