defmodule Mix.Tasks.Plumbline.Tune do
  @shortdoc "Report objective measurements for a coding agent"
  @moduledoc """
  Run `mix plumbline.tune --agent` for the project's objectives. Use `--only STEP`
  to focus on one objective or `--through readable` to select a checkpoint.
  Use `--challenge PATH` for the project defect challenge,
  and `--against PATH` to compare with an explicit JSON report. No files are saved.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest} =
      OptionParser.parse!(args,
        strict: [
          agent: :boolean,
          only: :string,
          through: :string,
          against: :string,
          challenge: :string
        ]
      )

    unless rest == [] and opts[:agent] == true,
      do:
        Mix.raise(
          "Usage: mix plumbline.tune --agent [--only STEP | --through NAME] [--against PATH] [--challenge PATH]"
        )

    opts |> Plumbline.Tune.run() |> JSON.encode!() |> IO.puts()
  end
end
