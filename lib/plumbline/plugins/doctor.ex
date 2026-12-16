defmodule Plumbline.Plugins.Doctor do
  @moduledoc "Check documentation and typespec coverage with Doctor."
  @behaviour Plumbline.Plugin
  @behaviour Doctor.Reporter

  alias Doctor.Reporters.Full
  alias Plumbline.Contract.{Context, Execution, Observation, Spec}

  @result_key "PLUMBLINE_DOCTOR_RUN"

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    Keyword.validate!(opts, [])
    override = File.regular?(".doctor.exs")
    spec = Spec.command(command(override))

    {:ok,
     %{
       spec
       | settings: %{standard: not override},
         result_file: {@result_key, :optional}
     }}
  end

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(_, %{result_file: nil}), do: {:ok, %Observation{}}

  def decode(_, %{result_file: data}) do
    with {:ok, rows} when is_list(rows) <- JSON.decode(data),
         true <- Enum.all?(rows, &(is_binary(&1) and &1 != "")) do
      {:ok, %Observation{findings: findings(rows)}}
    else
      _ -> {:error, "Invalid Doctor findings."}
    end
  end

  @doc "Retain one actionable finding per module from the Doctor reporter."
  @spec findings([String.t()]) :: [Observation.finding()]
  def findings(rows), do: Enum.map(rows, &%{message: &1, repair: &1})

  @doc "Summarize just this check's module repairs."
  @impl true
  @spec summary([String.t()]) :: String.t()
  def summary([action]), do: action
  def summary(actions), do: "#{length(actions)} modules need work · mix plumbline.climb"

  @impl true
  @spec check() :: Plumbline.Plugin.command()
  def check, do: command(File.regular?(".doctor.exs"))

  defp command(override) do
    {doctor, policy} =
      if override do
        {".doctor.exs", "project override (.doctor.exs)"}
      else
        {Application.app_dir(:plumbline, "priv/doctor.exs"),
         "100% module docs, function docs and specs, struct types (excludes test/support)"}
      end

    {["doctor", "--config-file", doctor, "--raise", "--failed"], policy}
  end

  @impl true
  @spec generate_report([Doctor.ModuleReport.t()], Doctor.Config.t()) :: :ok
  def generate_report(modules, config) do
    Full.generate_report(modules, config)

    path = System.get_env(@result_key, "")

    if Regex.match?(~r"\Acover/\.plumbline-[0-9A-F]{32}\.json\z", path) do
      findings =
        modules
        |> Enum.reject(&Doctor.ReportUtils.module_passed_validation?(&1, config))
        |> Enum.sort_by(&{-(&1.missed_docs + &1.missed_specs), &1.module})
        |> Enum.map(&repair/1)

      if findings != [] do
        File.mkdir_p!("cover")
        File.write!(path, JSON.encode!(findings), [:exclusive])
      end
    end

    :ok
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

  @impl true
  @spec gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil
  def gap({_, %{settings: %{standard: false}}}, _, _),
    do: "Use the standard Doctor policy to verify documentation."

  def gap(_, _, _), do: nil
end
