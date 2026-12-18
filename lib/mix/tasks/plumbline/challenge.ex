defmodule Mix.Tasks.Plumbline.Challenge do
  use Mix.Task

  @shortdoc "Find changes that the obligation tests miss"
  @moduledoc """
  Test one source change at a time in a separate test VM. The original
  proofs must pass before and after the run. Review survivors in the
  saved report. Unresolved survivors and stale reviews fail this command.

      mix plumbline.challenge
      mix plumbline.challenge pricing.I1
      mix plumbline.challenge pricing.I1 --control test/pricing_test.exs
      mix plumbline.challenge order.I2 --module Delivery
      mix plumbline.challenge pricing.I1 --only m001,m002
      mix plumbline.challenge macros.I1 --macros --caller lib/example.ex

  The default seed is 0. The default timeout per test is 3000 ms.
  Use `--module` for a specific project module. Focused runs with `--only`
  or `--module` keep a separate report. Repeat `--caller` in build order.

  Repeat `--control test/path_test.exs` to compare other ExUnit tests
  against surviving changes for one group. Choose separate files under
  `test/`. The comparisons give no proof credit. They require a passing
  baseline and cannot run with `--macros`.

  A standalone feature needs an explicit module. Read the tagged proof
  to identify the implementation. Run `mix plumbline.climb --agent` after
  a challenge, including when a surviving change gives exit code 1.
  """

  @switches [
    control: :keep,
    only: :keep,
    module: :keep,
    macros: :boolean,
    caller: :keep,
    seed: :integer,
    timeout: :integer
  ]

  @impl true
  @spec run([String.t()]) :: :ok
  def run(["--help"]), do: IO.puts(@moduledoc)
  def run(args), do: execute(args, &Plumbline.Mutation.run/2)

  @doc "Validate the requested scope before compiling any changed source."
  @spec execute([String.t()], function()) :: :ok
  def execute(args, runner) do
    {opts, names, bad} = OptionParser.parse(args, strict: @switches)

    if bad != [] or Keyword.get(opts, :seed, 0) < 0 or Keyword.get(opts, :timeout, 3000) < 1,
      do:
        Mix.raise(
          "Use mix plumbline.challenge [GROUP ...] with a nonnegative seed and a positive timeout."
        )

    if opts[:caller] && !opts[:macros], do: Mix.raise("Use --caller with --macros.")

    results = runner.(names, opts)
    count = Enum.sum_by(results, &length(&1["problems"]))

    if count > 0 do
      hint =
        if opts[:module] || opts[:only],
          do: "See the focused report above.",
          else: "Run mix plumbline.climb --agent."

      Mix.raise("Review #{count} mutation finding(s). #{hint}", exit_status: 1)
    end

    :ok
  end
end
