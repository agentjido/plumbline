defmodule Plumbline.Digest do
  @moduledoc "Stable identities for policy and evidence."

  @doc "Hash a term independently of map insertion order."
  @spec hash(term()) :: String.t()
  def hash(value) do
    value
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16()
  end

  @doc "Identify the selected files by relative path and SHA-256 without evaluating them."
  @spec files([Path.t()]) :: %{Path.t() => String.t()}
  def files(paths) do
    for file <- paths,
        File.regular?(file),
        into: %{},
        do: {file, :crypto.hash(:sha256, File.read!(file)) |> Base.encode16()}
  end
end
