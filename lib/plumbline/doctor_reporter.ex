defmodule Plumbline.DoctorReporter do
  @moduledoc "Keep Doctor's full report and collect one repair per failed module for climb."
  @behaviour Doctor.Reporter

  alias Doctor.Reporters.Full

  @doc "Collect the child task's findings for this run only."
  @spec collect((String.t() -> [String.t()])) :: {[String.t()], [String.t()]}
  def collect(run) do
    id = Base.encode16(:crypto.strong_rand_bytes(16))

    try do
      failures = run.(id)
      details = if "doctor" in failures, do: read(id), else: []
      {failures, details}
    after
      File.rm(path(id))
    end
  end

  @impl true
  @spec generate_report([Doctor.ModuleReport.t()], Doctor.Config.t()) :: :ok
  def generate_report(modules, config) do
    Full.generate_report(modules, config)

    id = System.get_env("PLUMBLINE_DOCTOR_RUN", "")

    if Regex.match?(~r/\A[0-9A-F]{32}\z/, id) do
      findings =
        modules
        |> Enum.reject(&Doctor.ReportUtils.module_passed_validation?(&1, config))
        |> Enum.sort_by(&{-(&1.missed_docs + &1.missed_specs), &1.module})
        |> Enum.map(&repair/1)

      if findings != [] do
        File.mkdir_p!("cover")
        File.write(path(id), JSON.encode!(findings), [:exclusive])
      end
    end

    :ok
  end

  defp path(id), do: Path.join("cover", ".plumbline-doctor-#{id}.json")

  defp read(id) do
    with {:ok, text} <- File.read(path(id)),
         {:ok, rows} when is_list(rows) <- JSON.decode(text) do
      rows
    else
      _ -> []
    end
  end

  defp repair(row) do
    gaps = [
      {row.missed_docs, "@doc"},
      {row.missed_specs, "@spec"},
      {if(row.has_module_doc || row.is_protocol_implementation, do: 0, else: 1), "@moduledoc"},
      {if(row.has_struct_type_spec == false, do: 1, else: 0), "struct type"}
    ]

    missing = for {count, kind} <- gaps, count > 0, do: describe(count, kind)
    "#{row.module} (#{row.file}) · Add #{Enum.join(missing, ", ")}."
  end

  defp describe(1, "struct type"), do: "a struct type"
  defp describe(1, kind), do: "1 #{kind} entry"
  defp describe(count, kind), do: "#{count} #{kind} entries"
end
