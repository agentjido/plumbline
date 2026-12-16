defmodule Plumbline.Plugins.Doctor do
  @moduledoc "Check documentation and typespec coverage with Doctor."
  @behaviour Plumbline.Plugin

  alias Plumbline.Plugin.{Context, Execution, Observation, Spec}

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
         result_file: {"PLUMBLINE_DOCTOR_RUN", :optional}
     }}
  end

  @impl true
  @spec decode(Spec.t(), Execution.t()) :: {:ok, Observation.t()} | {:error, String.t()}
  def decode(_, %{result_file: nil}), do: {:ok, %Observation{}}

  def decode(_, %{result_file: data}) do
    case JSON.decode(data) do
      {:ok, rows} when is_list(rows) ->
        if Enum.all?(rows, &(is_binary(&1) and &1 != "")),
          do: {:ok, %Observation{findings: findings(rows)}},
          else: {:error, "Invalid Doctor findings."}

      _ ->
        {:error, "Invalid Doctor findings."}
    end
  end

  @doc "Retain one actionable finding per module from the Doctor reporter."
  @spec findings([String.t()]) :: [Observation.finding()]
  def findings(rows), do: Enum.map(rows, &%{message: &1, repair: &1})

  @doc "Summarize just this check's module repairs."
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
end
