defmodule Mix.Tasks.Plumbline.Api.Generate do
  use Mix.Task

  alias Plumbline.API

  @shortdoc "Generate a public API test for a module in this project"
  @moduledoc """
  Run `mix plumbline.api.generate MyModule` in a Mix project.
  Review the new contract in `test/plumbline/api`. Existing files are never replaced.
  """

  @impl true
  @spec run([String.t()]) :: :ok
  def run([name]) do
    unless Regex.match?(~r/\A[A-Z][a-zA-Z0-9_]*(?:\.[A-Z][a-zA-Z0-9_]*)*\z/, name) do
      Mix.raise("Expected an Elixir module name, got #{inspect(name)}.")
    end

    Mix.Task.run("compile")
    beam = Path.join(Mix.Project.compile_path(), "Elixir.#{name}.beam")
    unless File.regular?(beam), do: Mix.raise("No compiled module #{name} in this project.")

    module = Module.concat([name])
    path = Path.join("test/plumbline/api", Macro.underscore(module) <> "_test.exs")
    source = render(module)
    File.mkdir_p!(Path.dirname(path))

    case File.write(path, source, [:exclusive]) do
      :ok ->
        Mix.shell().info("Created #{path}. Review it and run mix test #{path}.")

      {:error, :eexist} ->
        Mix.raise("Refusing to overwrite #{path}. Review the existing contract.")

      {:error, reason} ->
        Mix.raise("Cannot write #{path}. #{:file.format_error(reason)}")
    end
  end

  def run(_), do: Mix.raise("Usage: mix plumbline.api.generate MyModule")

  defp render(module) do
    body = Enum.join(API.declarations(module), "\n")

    """
    defmodule Plumbline.Api.#{inspect(module)}Test do
      use Plumbline.APICase, async: true

      public_api #{inspect(module)} do
        #{body}
      end
    end
    """
    |> Code.format_string!()
    |> IO.iodata_to_binary()
    |> Kernel.<>("\n")
  rescue
    error in ArgumentError -> Mix.raise(Exception.message(error))
  end
end
