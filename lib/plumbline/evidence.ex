defmodule Plumbline.Evidence do
  @moduledoc "Local CI observations for read-only reports. CI never uses these to pass a check."

  alias Plumbline.Inventory
  alias Plumbline.Plan
  alias Plumbline.Plugins.Format
  alias Plumbline.Standards

  @results "cover/plumbline-run.json"
  # Unversioned records can contain failures classified by command instead of plan ID.
  @version 2
  @generated ~w(test/contracts/coverage.json test/contracts/coverage.static.json)
  @inputs ~w(mix.exs mix.lock .formatter.exs .credo.exs .doctor.exs .plumbline.exs
              .ex_dna.exs .reach.exs .dialyzer_ignore.exs config/**/* lib/**/* priv/**/* test/**/* maintainer/lib/**/* guides/**/* examples/**/* docs/components/**/* *.md)

  @doc "Identify the project inputs, effective checks and Mix environment for this run."
  @spec fingerprint(Plan.t()) :: String.t() | nil
  def fingerprint(plan) do
    formatter = if enabled?(plan, :format), do: Format.inputs(), else: {:ok, []}

    case formatter do
      {:ok, paths} ->
        files = Enum.flat_map(@inputs, &Path.wildcard(&1, match_dot: true))

        pages =
          if enabled?(plan, :inventory) or enabled?(plan, :components),
            do: Inventory.component_pages(),
            else: []

        hash(plan, files ++ pages ++ Enum.map(paths, &Path.relative_to_cwd/1))

      :unknown ->
        Mix.shell().error("Cannot reuse results. Use literal file patterns in .formatter.exs.")
        nil
    end
  end

  defp enabled?(plan, key), do: match?({_, _, {_, _}}, List.keyfind(plan, key, 0))

  defp hash(plan, paths) do
    inputs =
      for path <- Enum.sort(Enum.uniq(paths)),
          path not in @generated,
          File.regular?(path) do
        {path, :crypto.hash(:sha256, File.read!(path))}
      end

    data =
      {@version, Mix.env(), System.version(), Mix.Project.config()[:app], Standards.ordered(),
       plan, inputs}

    :crypto.hash(:sha256, :erlang.term_to_binary(data)) |> Base.encode16()
  end

  @doc "Record the measurements of this run, including failed checks."
  @spec save(String.t() | nil, [String.t()], number() | nil, [String.t()]) :: :ok
  def save(key, failures, coverage, doctor \\ []) do
    File.mkdir_p!("cover")
    data = %{version: @version, key: key, failures: failures, coverage: coverage, doctor: doctor}

    # Concurrent readers must see one complete assessment.
    tmp = @results <> "." <> Base.encode16(:crypto.strong_rand_bytes(16))

    try do
      File.write!(tmp, JSON.encode!(data), [:exclusive])
      File.rename!(tmp, @results)
    after
      File.rm(tmp)
    end
  end

  @doc "Ignore stale, missing and malformed results."
  @spec read(Plan.t()) :: {{atom(), [String.t()], number() | nil}, [String.t()]}
  def read(plan) do
    with {:ok, text} <- File.read(@results),
         {:ok,
          %{"version" => @version, "key" => key, "failures" => failed, "coverage" => pct} = data} <-
           JSON.decode(text),
         true <- is_list(failed) and Enum.all?(failed, &is_binary/1),
         true <- is_nil(pct) or (is_number(pct) and pct >= 0 and pct <= 100) do
      if fingerprint(plan) == key and is_binary(key) do
        {{:measured, failed, pct}, details(data["doctor"])}
      else
        {{:stale, [], nil}, []}
      end
    else
      _ -> {{:unmeasured, [], nil}, []}
    end
  end

  defp details(rows) when is_list(rows), do: Enum.filter(rows, &is_binary/1)
  defp details(_), do: []
end
