defmodule Plumbline.Plugins.Findings do
  @moduledoc false
  alias Plumbline.{Check, Config, Plugin}

  @doc "Build a required check for each named fact with a maximum of zero findings."
  @spec checks(String.t(), [atom()]) :: [Check.t()]
  def checks(prefix, names) do
    for name <- names, do: Check.new!(:required, "#{prefix}.#{name}", max: 0)
  end

  @doc "Select plugin checks in the order given by `:only`. Reject unknown or repeated names."
  @spec select!(module(), keyword(), keyword()) :: [Check.t()]
  def select!(plugin, opts, extra \\ []) do
    opts = Keyword.validate!(opts, [:only | Keyword.keys(extra)])
    checks = Config.bind(plugin, Keyword.merge(extra, Keyword.delete(opts, :only)))

    case Keyword.fetch(opts, :only) do
      :error ->
        checks

      {:ok, names} ->
        unless is_list(names) and names != [] and Enum.all?(names, &is_atom/1) and
                 Enum.uniq(names) == names,
               do:
                 raise(ArgumentError, "expected a nonempty list of unique check names for :only")

        for name <- names do
          Enum.find(checks, &String.ends_with?(&1.fact, ".#{name}")) ||
            raise ArgumentError, "unknown check #{inspect(name)} for #{inspect(plugin)}"
        end
    end
  end

  @doc "Count findings per fact and retain successful readings if another check raises a collection error."
  @spec collect([String.t()], String.t(), (String.t() -> [String.t()])) :: Plugin.reading()
  def collect(keys, source, check) do
    keys |> Enum.map(&collect_one(&1, source, check)) |> Plugin.combine()
  end

  defp collect_one(key, source, check) do
    lines = Enum.sort(check.(key))
    reading(key, length(lines), lines, %{source: source})
  rescue
    e in [ArgumentError, File.Error, Mix.Error, Regex.CompileError] ->
      Plugin.result([key], {:error, Exception.message(e)})
  end

  @doc "Pair a measurement with its individual findings and a printable summary when findings exist."
  @spec reading(String.t(), number(), [String.t()], map()) :: Plugin.reading()
  def reading(key, value, lines, details) do
    evidence = Map.put(details, :findings, lines)

    evidence =
      if lines == [], do: evidence, else: Map.put(evidence, :output, Enum.join(lines, "\n"))

    {%{key => value}, evidence: %{key => evidence}}
  end
end
