defmodule Plumbline.HTTPTest do
  use ExUnit.Case, async: true

  alias Plumbline.{Assessment, Check, Standard}

  @loopback {127, 0, 0, 1}
  @socket [:binary, active: false, packet: :line]
  @standard Standard.new!("service", [
              Check.new!("limit", "timeout", max: 60, repairable: true),
              Check.new!("goal", "timeout", max: 30, required: false)
            ])

  test "one HTTP read serves two checks and a guarded reset requires fresh verification" do
    {:ok, listener} = :gen_tcp.listen(0, [{:ip, @loopback} | @socket])
    {:ok, port} = :inet.port(listener)
    server = Task.async(fn -> serve(listener, 90, []) end)

    stale = Plumbline.assess(@standard, %{"timeout" => 80})
    assert :conflict = reset(port, stale, ["service.limit"])

    current = observe(port)
    assert [%{gap: 30, action: :plan}, %{gap: 60, action: :review}] = current.results
    assert :denied = reset(port, current, [])
    assert :verified = reset(port, current, ["service.limit"])
    assert :unchanged = reset(port, observe(port), ["service.limit"])

    :ok = :gen_tcp.close(listener)
    assert ~w(GET GET GET POST GET GET) == Task.await(server)

    offline = observe(port)
    refute Assessment.passed?(offline)
    assert %{"timeout" => _} = offline.errors
    for row <- offline.results, do: assert(%{status: :unknown, action: :blocked} = row)
    assert :blocked = reset(port, offline, ["service.limit"])
  end

  defp observe(port) do
    case request(port, "GET /timeout") do
      {:ok, seconds} -> Plumbline.assess(@standard, %{"timeout" => seconds})
      {:error, reason} -> Plumbline.assess(@standard, %{}, errors: %{"timeout" => reason})
    end
  end

  defp reset(port, %{results: [limit | _]}, allowed) do
    cond do
      limit.action == :none ->
        :unchanged

      limit.action != :plan ->
        :blocked

      limit.id not in allowed ->
        :denied

      hd(observe(port).results) != limit ->
        :conflict

      true ->
        {:ok, _} = request(port, "POST /reset")
        if Assessment.met?(observe(port)), do: :verified, else: :unverified
    end
  end

  defp request(port, command) do
    with {:ok, socket} <- :gen_tcp.connect(@loopback, port, @socket, 1_000) do
      :ok = :gen_tcp.send(socket, command <> " HTTP/1.0\r\n\r\n")
      {:ok, "HTTP/1.0 200 OK\r\n"} = :gen_tcp.recv(socket, 0, 1_000)
      {:ok, "\r\n"} = :gen_tcp.recv(socket, 0, 1_000)
      {:ok, body} = :gen_tcp.recv(socket, 0, 1_000)
      :ok = :gen_tcp.close(socket)
      {:ok, String.to_integer(String.trim(body))}
    end
  end

  defp serve(listener, seconds, methods) do
    case :gen_tcp.accept(listener) do
      {:ok, socket} ->
        {:ok, line} = :gen_tcp.recv(socket, 0, 1_000)
        {:ok, "\r\n"} = :gen_tcp.recv(socket, 0, 1_000)
        [method, _, _] = String.split(line)
        seconds = if method == "POST", do: 30, else: seconds
        :ok = :gen_tcp.send(socket, "HTTP/1.0 200 OK\r\n\r\n#{seconds}\n")
        :ok = :gen_tcp.close(socket)
        serve(listener, seconds, [method | methods])

      {:error, :closed} ->
        Enum.reverse(methods)
    end
  end
end
