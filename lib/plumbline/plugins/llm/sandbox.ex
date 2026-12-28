defmodule Plumbline.Plugins.LLM.Sandbox do
  @moduledoc false

  @sandbox "/usr/bin/sandbox-exec"

  @spec available!() :: :ok
  def available! do
    unless :os.type() == {:unix, :darwin} and File.regular?(@sandbox),
      do: raise(ArgumentError, "Live Codex climbs require macOS sandbox-exec")

    :ok
  end

  # The authenticated CLI receives a snapshot on stdin. Keep it away from
  # both the original project and the directory containing accepted work.
  @writer """
  (version 1)
  (allow default)
  (deny file-write*)
  (deny file-read-data (subpath (param "SOURCE")) (subpath (param "OUTPUT")))
  (allow file-write* (subpath (param "TEMP")) (literal "/dev/null"))
  """

  @spec writer(Path.t(), Path.t(), Path.t(), [String.t()]) :: map()
  def writer(tmp, out, exe, args) do
    available!()
    params = ["SOURCE=" <> File.cwd!(), "OUTPUT=" <> out, "TEMP=" <> tmp]

    %{
      executable: @sandbox,
      argv: flags(params) ++ ["-p", @writer, exe | args],
      cwd: tmp,
      env_mode: :replace,
      env: %{
        "HOME" => System.user_home!(),
        "TMPDIR" => tmp,
        "CODEX_SQLITE_HOME" => tmp,
        "PATH" => "/usr/bin:/bin"
      },
      runtime_timeout_ms: 480_000
    }
  end

  # Compilation and tests execute generated code. Only the disposable
  # directory is writable. Mix uses local TCP sockets for build locks.
  @verifier """
  (version 1)
  (allow default)
  (deny network*)
  (allow network-bind network-inbound network-outbound (local ip "localhost:*"))
  (allow network-outbound (remote ip "localhost:*"))
  (deny file-write*)
  (allow file-write* (subpath (param "COPY")) (literal "/dev/null"))
  (deny file-read-data (subpath (param "HOME")) (subpath (param "SOURCE")) (subpath (param "OUTPUT")))
  (allow file-read-data (subpath (param "COPY")) (subpath (param "DEPS"))
    (subpath (param "BUILD")) (subpath (param "OTP")) (subpath (param "ELIXIR"))
    (subpath (param "ARCHIVES")) (literal (param "PACKAGE"))
    (subpath (param "LIB")) (literal (param "MIX")))
  """

  @spec verify(Path.t(), String.t(), [String.t()], list(), [Path.t()]) :: {binary(), integer()}
  def verify(out, bin, args, env, siblings \\ []) do
    available!()
    root = File.cwd!()
    deps = List.keyfind(env, "MIX_DEPS_PATH", 0) |> elem(1)
    source = Path.dirname(deps)
    package = Path.expand("../../../..", __DIR__)
    elixir = Path.expand("../..", to_string(:code.lib_dir(:mix)))
    otp = to_string(:code.root_dir())
    archives = Path.join(System.user_home!(), ".mix/archives")
    home = Path.join(root, ".tmp")
    File.mkdir_p!(home)

    params = [
      "HOME=" <> System.user_home!(),
      "COPY=" <> root,
      "OUTPUT=" <> out,
      "SOURCE=" <> source,
      "DEPS=" <> deps,
      "BUILD=" <> Path.join(source, "_build"),
      "ELIXIR=" <> elixir,
      "OTP=" <> otp,
      "ARCHIVES=" <> archives,
      "PACKAGE=" <> package,
      "LIB=" <> Path.join(package, "lib"),
      "MIX=" <> Path.join(package, "mix.exs")
    ]

    # Protect every copied input, including scripts used by local checks.
    inputs = File.ls!(root) -- ~w(.tmp _build deps cover tmp)
    protected = Enum.with_index(inputs, fn path, i -> {"INPUT#{i}", Path.join(root, path)} end)
    reads = Enum.with_index(siblings, fn path, i -> {"DEP#{i}", path} end)
    params = params ++ Enum.map(protected ++ reads, fn {key, value} -> key <> "=" <> value end)

    profile =
      @verifier <>
        Enum.map_join(reads, "", fn {key, _} ->
          ~s|(allow file-read-data (subpath (param "#{key}")))\n|
        end) <>
        Enum.map_join(protected, "\n", fn {key, _} ->
          ~s|(deny file-write* (subpath (param "#{key}")))|
        end)

    build =
      List.keyfind(env, "MIX_BUILD_PATH", 0, {nil, Path.join(root, "_build/test")}) |> elem(1)

    clean =
      [
        "PATH=#{elixir}/bin:#{otp}/bin:/usr/bin:/bin",
        "HOME=" <> home,
        "TMPDIR=" <> home,
        "MIX_ARCHIVES=" <> archives,
        "ERL_FLAGS=+S 4:4",
        "ERL_LIBS=" <> Path.join(build, "lib")
      ] ++ Enum.map(env, fn {key, value} -> key <> "=" <> value end)

    System.cmd(
      @sandbox,
      Enum.concat([flags(params), ["-p", profile, "/usr/bin/env", "-i"], clean, [bin | args]]),
      stderr_to_stdout: true
    )
  end

  defp flags(params), do: Enum.flat_map(params, &["-D", &1])
end
