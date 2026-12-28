defmodule Plumbline.Evals.CustomPlugin.Reference do
  @moduledoc false
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Plugin}

  @impl true
  def check do
    [
      Check.new!(:required, "eval.complete", min: 1),
      Check.new!(:required, "eval.alias_failures", max: 0),
      Check.new!(:required, "eval.revision_failures", max: 0)
    ]
  end

  @impl true
  def options!(opts) do
    [read: read] = Keyword.validate!(opts, [:read])
    unless is_function(read, 0), do: raise(ArgumentError, "expected a zero-argument reader")
    [read: read]
  end

  @impl true
  def observe(keys, opts) do
    with {:ok, %{"expected" => n, "trials" => rows}} when is_integer(n) and n > 0 <-
           opts[:read].(),
         true <- is_list(rows) and length(rows) == n and Enum.all?(rows, &valid?/1) do
      facts = %{
        "eval.complete" => Enum.count(rows, &(&1["alias"] and &1["revision"])) / n,
        "eval.alias_failures" => Enum.count(rows, &(not &1["alias"])),
        "eval.revision_failures" => Enum.count(rows, &(not &1["revision"]))
      }

      Plugin.result(keys, {:ok, facts})
    else
      _ -> Plugin.result(keys, {:error, "No complete trial report."})
    end
  end

  defp valid?(%{"alias" => a, "revision" => r}), do: is_boolean(a) and is_boolean(r)
  defp valid?(_), do: false

  @impl true
  def recommend(%{status: :unknown}),
    do: "Restore the saved report and check each trial has both results."

  def recommend(%{fact: "eval.alias_failures"}),
    do: "Check alias resolution against the selected provider."

  def recommend(%{fact: "eval.revision_failures"}),
    do: "Compare the revision with the selected row's source."

  def recommend(_), do: "Inspect the scenarios that failed in each incomplete implementation."
end
