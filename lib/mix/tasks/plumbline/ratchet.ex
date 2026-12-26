defmodule Mix.Tasks.Plumbline.Ratchet do
  use Mix.Task
  alias Mix.Tasks.Plumbline, as: CLI
  alias Plumbline.Ratchet

  @usage "Usage: mix plumbline.ratchet --base REF [--head REF] [--pr N] [--help | -h]"
  @shortdoc "Compare the standard with its base commit"
  @moduledoc """
  #{@usage}

  Compare the required checks, recorded exceptions and API contracts of the
  head with those of the base commit. The head is this checkout, including
  uncommitted changes, unless you pass --head. Tightening passes. Each
  loosening needs a line in test/plumbline/approvals/N.standard in the head,
  where N is --pr. A breaking API change also needs a breaking version bump.

    --base   The commit to compare against. CI passes the first parent of the merge commit.
    --head   Read a commit instead of this checkout.
    --pr     The pull request number that names the approval file.
    --help, -h  Show this help.

  Each side runs in a separate BEAM with this project's code paths. This
  process only compares their JSON. Exit 1 on an unapproved loosening or
  when either side cannot be read.
  """

  @switches [base: :string, head: :string, pr: :integer, help: :boolean]
  # Never hand credentials to the process that evaluates a pull request's files.
  @secrets ~w(GITHUB_TOKEN GH_TOKEN ACTIONS_RUNTIME_TOKEN ACTIONS_ID_TOKEN_REQUEST_TOKEN HEX_API_KEY)

  @impl true
  def run(args) do
    CLI.utf8_output()
    {opts, rest, invalid} = OptionParser.parse(args, strict: @switches, aliases: [h: :help])

    cond do
      opts[:help] && rest == [] && invalid == [] -> Mix.shell().info(@moduledoc)
      rest != [] or invalid != [] or opts[:base] in [nil, ""] -> Mix.raise(@usage)
      check(opts).passed -> :ok
      true -> exit({:shutdown, 1})
    end
  end

  @doc false
  @spec check(keyword()) :: map()
  def check(opts) do
    # Load the comparison before any project file runs.
    Code.ensure_loaded!(Ratchet)
    tmp = Path.join(System.tmp_dir!(), "plumbline-ratchet-#{System.unique_integer([:positive])}")

    try do
      base_dir = extract!(opts[:base], Path.join(tmp, "base"))
      head_dir = if head = opts[:head], do: extract!(head, Path.join(tmp, "head")), else: "."
      base = snapshot!(base_dir, "base #{opts[:base]}", Path.join(tmp, "base.json"))
      head = snapshot!(head_dir, "head #{opts[:head] || "checkout"}", Path.join(tmp, "head.json"))
      path = opts[:pr] && Ratchet.approval_path(opts[:pr])

      result =
        Ratchet.verdict(Ratchet.compare(base, head), approval(head_dir, path),
          approval_path: path,
          base_version: base["version"],
          version: head["version"]
        )

      print(result, opts)
      result
    after
      File.rm_rf(tmp)
    end
  end

  defp extract!(ref, dir) do
    sha =
      case git(["rev-parse", "--verify", "--quiet", ref <> "^{commit}"]) do
        {sha, 0} -> String.trim(sha)
        _ -> Mix.raise("Cannot read #{ref}. Fetch the base commit before the ratchet runs.")
      end

    File.mkdir_p!(dir)
    tar = dir <> ".tar"

    with {_, 0} <- git(["archive", "--format=tar", "-o", tar, sha]),
         {_, 0} <- System.cmd("tar", ["-xf", tar, "-C", dir], stderr_to_stdout: true) do
      dir
    else
      {output, _} -> Mix.raise("Cannot extract #{ref}: #{String.trim(output)}")
    end
  end

  defp git(args), do: System.cmd("git", args, stderr_to_stdout: true)

  defp snapshot!(dir, label, out) do
    paths = Enum.flat_map(:code.get_path(), &["-pa", List.to_string(&1)])
    env = [{"PLUMBLINE_RATCHET_OUT", Path.expand(out)} | Enum.map(@secrets, &{&1, nil})]
    code = ~s|Plumbline.Ratchet.dump(System.fetch_env!("PLUMBLINE_RATCHET_OUT"))|

    {output, status} =
      System.cmd(System.find_executable("elixir"), paths ++ ["-e", code],
        cd: dir,
        env: env,
        stderr_to_stdout: true
      )

    with 0 <- status,
         {:ok, json} <- File.read(out),
         {:ok, %{"checks" => %{}, "contracts" => %{}, "ignores" => %{}} = snapshot} <-
           JSON.decode(json) do
      snapshot
    else
      _ -> Mix.raise("Cannot read the standard of #{label}:\n#{String.trim(output)}")
    end
  end

  defp approval(_, nil), do: nil

  defp approval(dir, path) do
    case File.read(Path.join(dir, path)) do
      {:ok, source} -> Ratchet.parse_approval(source)
      {:error, :enoent} -> nil
      {:error, reason} -> {:error, "cannot read: #{:file.format_error(reason)}"}
    end
  end

  defp print(%{findings: findings, problems: problems, passed: passed}, opts) do
    shell = Mix.shell()
    shell.info("Ratchet #{opts[:head] || "checkout"} against #{opts[:base]}")
    if findings == [], do: shell.info("  No change to the standard.")

    for {kind, text} <- findings do
      mark = %{tightened: "↑", loosened: "↓", breaking: "!"}[kind]
      shell.info("  #{mark} #{text}")
    end

    Enum.each(problems, &shell.error("✗ " <> &1))
    shell.info(if passed, do: "Ratchet passed", else: "Ratchet failed")
  end
end
