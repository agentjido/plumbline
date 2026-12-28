defmodule Plumbline.Plugins.Mutation do
  @moduledoc "Read the results of explicit mutation runs without executing tests."
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Plugin}
  alias Plumbline.Plugins.Mutation.{Matrix, Reviews, Target}

  @fact "mutation.survivors"

  @impl true
  def check, do: Check.new!(:required, @fact, max: 0)

  @impl true
  def recommend(%{fact: "mutation.targets", status: :drift}),
    do: "Add a target in test/plumbline/mutations/ for one expression and its ExUnit tests."

  def recommend(%{fact: "mutation.unreviewed", evidence: %{findings: [first | _]}}), do: first

  def recommend(%{evidence: %{reports: reports}}) do
    report = Enum.find(reports, &(&1.survivors != []))
    {hd(report.survivors), ["mix", "plumbline.mutate", report.target]}
  end

  def recommend(%{error: message}) when is_binary(message), do: message
  def recommend(_), do: nil

  @impl true
  def prompt(%{fact: "mutation.targets", status: :drift} = row) do
    Plumbline.Prompt.gap(
      row,
      "#{recommend(row)} Choose a boundary from the spec. Verify with `#{Enum.join(row.verify, " ")}`."
    )
  end

  def prompt(%{status: :drift, verify: args} = row) do
    Plumbline.Prompt.gap(
      row,
      "Compare the surviving expression and the original with the specified outcome for a concrete input. " <>
        "Review each configured suite separately. Add a test or law for any missing rule. " <>
        "Leave equivalence decisions to the reviewer. Run `#{Enum.join(args, " ")}` and report each outcome."
    )
  end

  def prompt(_), do: nil

  @impl true
  def options!(opts) do
    opts = Keyword.validate!(opts, targets: :all)
    names = opts[:targets]

    unless names == :all or
             (is_list(names) and names != [] and
                Enum.all?(names, &Target.valid_name?/1) and
                Enum.uniq(names) == names),
           do: raise(ArgumentError, "expected unique mutation target names")

    opts
  end

  @doc false
  def targets(opts) do
    case Keyword.get(opts, :targets, :all) do
      :all ->
        Enum.map(Path.wildcard("test/plumbline/mutations/*.exs"), &Path.basename(&1, ".exs"))

      names ->
        names
    end
  end

  @impl true
  def observe(keys, opts) do
    names = targets(opts)

    keys
    |> Enum.map(fn
      "mutation.targets" = key -> {%{key => length(names)}, evidence: %{key => %{targets: names}}}
      key when key in [@fact, "mutation.unreviewed"] -> survivors(key, names)
    end)
    |> Plugin.combine()
  end

  defp survivors(key, names) do
    if names == [], do: raise(ArgumentError, "Add a target in test/plumbline/mutations/.")

    reports = Enum.map(names, &read!/1)
    survivors = Enum.flat_map(reports, &findings(key, &1))
    source = %{source: "mix plumbline.mutate", reports: reports, findings: survivors}

    source =
      if survivors == [], do: source, else: Map.put(source, :output, Enum.join(survivors, "\n"))

    {%{key => length(survivors)}, evidence: %{key => source}}
  rescue
    e in [ArgumentError, File.Error, SyntaxError, TokenMissingError, MismatchedDelimiterError] ->
      Plugin.result([key], {:error, Exception.message(e)})
  end

  defp findings(@fact, report), do: report.survivors

  defp findings("mutation.unreviewed", report) do
    for %{review: nil} = row <- report.cases,
        do:
          "Review #{report.target} #{row.site} in #{row.suite} against #{row.file}. #{Reviews.hint(row)}"
  end

  defp read!(name) do
    plan = Target.load!(name)

    with {:ok, raw} <- File.read(plan.report),
         {:ok, report} <- JSON.decode(raw) do
      review!(plan, report)
    else
      _ ->
        raise ArgumentError, "Missing or unreadable evidence. Run mix plumbline.mutate #{name}."
    end
  end

  @doc false
  def review!(plan, report) do
    outcomes = Matrix.validate!(plan, report)
    Reviews.analyze(plan, report["results"], outcomes)
  end
end
