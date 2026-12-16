defmodule Plumbline.Plugins.Credo do
  @moduledoc "Run strict Credo with the host configuration."
  @behaviour Plumbline.Plugin

  alias Plumbline.Contract.{Context, Spec}

  @impl true
  @spec plan(Context.t(), keyword()) :: {:ok, Spec.t()}
  def plan(_, opts) do
    command = check(opts)
    {:ok, %{Spec.command(command) | settings: %{strict: Keyword.get(opts, :strict, true)}}}
  end

  @impl true
  @spec check(keyword()) :: Plumbline.Plugin.command()
  def check(opts \\ []) do
    case Keyword.validate!(opts, strict: true)[:strict] do
      true -> {~w(credo --strict), "strict"}
      false -> {~w(credo), "project defaults"}
      _ -> Mix.raise("Expected a boolean for credo strict.")
    end
  end

  @impl true
  @spec detail(map() | nil) :: String.t()
  def detail(nil), do: ""

  def detail(_) do
    case Enum.filter(~w(.credo.exs config/.credo.exs), &File.regular?/1) do
      [] -> ""
      files -> " · " <> Enum.join(files, ", ")
    end
  end

  @impl true
  @spec gap({String.t(), term()} | nil, map() | nil, number() | nil) :: String.t() | nil
  def gap({_, %{settings: %{strict: true}}}, _, _), do: nil
  def gap(_, _, _), do: "Enable strict Credo."
end
