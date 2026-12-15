defmodule Plumbline.Evidence do
  @moduledoc "Local CI observations for read-only reports. CI never uses these to pass a check."

  alias Plumbline.Plan
  alias Plumbline.Standards

  @results "cover/plumbline-run.json"
  @generated ~w(test/contracts/coverage.json test/contracts/coverage.static.json)
  @inputs ~w(mix.exs mix.lock .formatter.exs .credo.exs .doctor.exs .plumbline.exs
              .ex_dna.exs .reach.exs .dialyzer_ignore.exs config/**/* lib/**/* priv/**/* test/**/* maintainer/lib/**/* guides/**/* examples/**/* docs/components/**/* *.md)

  @doc "Identify the project inputs, effective checks and Mix environment for this run."
  @spec fingerprint(Plan.t()) :: String.t()
  def fingerprint(plan) do
    inputs =
      for glob <- @inputs,
          path <- Path.wildcard(glob, match_dot: true),
          path not in @generated,
          File.regular?(path) do
        {path, :crypto.hash(:sha256, File.read!(path))}
      end

    data =
      {Mix.env(), System.version(), Mix.Project.config()[:app], Standards.ordered(), plan, inputs}

    :crypto.hash(:sha256, :erlang.term_to_binary(data)) |> Base.encode16()
  end

  @doc "Record the measurements of this run, including failed checks."
  @spec save(String.t(), [String.t()], number() | nil, [String.t()]) :: :ok
  def save(key, failures, coverage, doctor \\ []) do
    File.mkdir_p!("cover")

    File.write!(
      @results,
      JSON.encode!(%{key: key, failures: failures, coverage: coverage, doctor: doctor})
    )
  end

  @doc "Ignore stale, missing and malformed results."
  @spec read(Plan.t()) :: {{atom(), [String.t()], number() | nil}, [String.t()]}
  def read(plan) do
    with {:ok, text} <- File.read(@results),
         {:ok, %{"key" => key, "failures" => failed, "coverage" => pct} = data} <-
           JSON.decode(text),
         true <- is_list(failed) and Enum.all?(failed, &is_binary/1),
         true <- is_nil(pct) or (is_number(pct) and pct >= 0 and pct <= 100) do
      if key == fingerprint(plan) do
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
