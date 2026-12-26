defmodule Plumbline.Plugins.Examples do
  @moduledoc false
  alias Plumbline.Plugins.TestSuite

  @platforms [:linux, :macos, :windows]

  @doc """
  Require test results for each numbered lesson and its mirrored test files.

  Use `skip` to map a lesson directory to the platforms where it cannot run
  and the reason. The report shows that lesson as skipped there.
  """
  @spec checks(keyword()) :: [Plumbline.Check.t()]
  def checks(opts) do
    skips = skips!(Keyword.validate!(opts, skip: %{})[:skip])

    case lessons(skips) do
      [] -> raise ArgumentError, "expected numbered lessons under examples/"
      checks -> checks
    end
  end

  @doc "Return one check per numbered lesson present in the package."
  @spec lessons(map()) :: [Plumbline.Check.t()]
  def lessons(skips \\ %{}) do
    dirs =
      for dir <- Path.wildcard("examples/[0-9][0-9]_*/[0-9][0-9]_[0-9][0-9]_*"),
          File.dir?(dir),
          do: dir

    case Map.keys(skips) -- dirs do
      [] -> :ok
      [dir | _] -> raise ArgumentError, "cannot skip #{dir}. It is not a numbered lesson"
    end

    for dir <- dirs do
      files =
        for root <- [dir, "test/" <> dir],
            path <- Path.wildcard(root <> "/**/*_test.exs"),
            do: path

      id = dir |> Path.basename() |> String.replace(~r/[^\w-]/, "_")

      "examples.lesson_#{id}"
      |> TestSuite.select(%{
        min: 1,
        tags: %{},
        lesson: dir,
        files: files,
        include: ["example"]
      })
      |> skip(skips[dir], platform())
    end
  end

  # Record the declaration on every platform so a ratchet can compare it.
  defp skip(check, %{on: platforms, reason: reason} = declared, platform) do
    check = put_in(check.metadata[:exemption], declared)

    if platform in platforms,
      do: put_in(check.metadata[:skip], %{reason: reason, platform: platform}),
      else: check
  end

  defp skip(check, nil, _), do: check

  defp skips!(skips) when is_map(skips) do
    Map.new(skips, fn {dir, opts} ->
      unless is_binary(dir) and Keyword.keyword?(opts),
        do: raise(ArgumentError, "expected :skip to map lesson directories to options")

      opts = Keyword.validate!(opts, [:on, :reason])
      platforms = opts[:on]
      reason = opts[:reason]

      unless is_list(platforms) and platforms != [] and Enum.all?(platforms, &(&1 in @platforms)),
        do: raise(ArgumentError, "skip #{dir} :on a list of #{inspect(@platforms)}")

      unless is_binary(reason) and String.trim(reason) != "",
        do: raise(ArgumentError, "give a :reason to skip #{dir}")

      {dir, %{on: platforms, reason: reason}}
    end)
  end

  defp skips!(_), do: raise(ArgumentError, "expected :skip to map lesson directories to options")

  defp platform do
    case :os.type() do
      {:unix, :darwin} -> :macos
      {:win32, _} -> :windows
      {_, name} -> name
    end
  end
end
