defmodule Plumbline.Plugins.HTTP do
  @moduledoc false
  alias Plumbline.{Check, Plugin}

  @doc "Bind status, latency, header and JSON expectations to one endpoint."
  @spec checks(keyword()) :: [Plumbline.Check.t()]
  def checks(opts) do
    opts =
      Keyword.validate!(opts, [
        :url,
        :name,
        :latency_ms,
        status: 200,
        headers: [],
        json: [],
        method: :get,
        timeout: 5000,
        max_bytes: 1_048_576
      ])

    validate!(URI.new(opts[:url] || ""), opts)
    prefix = if opts[:name], do: "http.#{opts[:name]}", else: "http"
    read = Keyword.take(opts, [:url, :timeout, :max_bytes, :method])

    latency =
      if opts[:latency_ms], do: [{"latency_ms", [max: opts[:latency_ms], unit: "ms"]}], else: []

    fields =
      for {kind, pairs} <- [{"header", opts[:headers]}, {"body", opts[:json]}],
          pair <- pairs do
        {key, expected} = pair
        {"#{kind}.#{key}", [equals: expected]}
      end

    for {field, rule} <- [{"status", [equals: opts[:status]]} | latency ++ fields] do
      unless valid?(field), do: raise(ArgumentError, "invalid HTTP field #{field}")
      check = Check.new!(:required, "#{prefix}.#{field}", rule)
      %{check | metadata: %{provider: {__MODULE__, [prefix: prefix, request: read]}}}
    end
  end

  @doc "Read only selected fields and keep response data out of diagnostics."
  @spec observe([String.t()], keyword()) :: Plumbline.Plugin.reading()
  def observe(keys, opts) do
    request = opts[:request]
    reader = opts[:http_reader] || (&fetch/2)

    case read(reader, request) do
      {:ok, response, ms} ->
        body =
          if Enum.any?(keys, &String.starts_with?(&1, opts[:prefix] <> ".body.")),
            do: decode(response.body)

        source = %{source: "HTTP #{request[:method]}", http_status: response.status}

        keys
        |> Enum.map(fn key ->
          name = String.replace_prefix(key, opts[:prefix] <> ".", "")
          reading(key, field(name, response, ms, body), source)
        end)
        |> Plugin.combine()

      {:error, _} = error ->
        Plugin.result(keys, error)
    end
  end

  # Per-chunk receive timeouts alone let a slow stream extend the request indefinitely.
  defp read(reader, request) do
    task = Task.async(fn -> reader.(request[:url], request) end)

    case Task.yield(task, request[:timeout]) do
      {:ok, result} ->
        result

      nil ->
        Task.shutdown(task, :brutal_kill)
        {:error, :timeout}
    end
  end

  defp reading(key, {:error, reason}, source),
    do: {%{}, errors: %{key => reason}, evidence: %{key => source}}

  defp reading(key, value, source),
    do: {%{key => value}, evidence: %{key => source}}

  @doc "Distinguish a failed read from a measured mismatch."
  @spec recommend(map()) :: String.t()
  def recommend(%{status: :unknown, fact: key}),
    do: "Check the endpoint and response field for #{key}."

  def recommend(row), do: "Check #{row.fact} against #{inspect(row.target)}."

  defp valid?("header." <> name),
    do:
      name not in ~w(set-cookie authorization proxy-authorization cookie) and
        Regex.match?(~r/\A[a-z0-9_-]+\z/, name)

  defp valid?("body." <> path), do: "" not in String.split(path, ".")
  defp valid?(key), do: key in ~w(status latency_ms)

  defp field("status", response, _, _), do: response.status
  defp field("latency_ms", _, ms, _), do: ms

  defp field("header." <> name, response, _, _) do
    case Req.Response.get_header(response, name) do
      [value] -> value
      [] -> nil
      _ -> {:error, :ambiguous_header}
    end
  end

  defp field("body." <> path, _, _, {:ok, body}) do
    case lookup(body, String.split(path, ".")) do
      v when is_boolean(v) or is_number(v) or is_binary(v) -> v
      _ -> nil
    end
  end

  defp field(_, _, _, error), do: error

  defp lookup(data, []), do: data
  defp lookup(data, [key | rest]) when is_map(data), do: lookup(data[key], rest)
  defp lookup(_, _), do: nil

  defp decode(body) do
    case JSON.decode(body) do
      {:ok, data} -> {:ok, data}
      _ -> {:error, :invalid_json}
    end
  end

  defp validate!({:ok, %URI{scheme: scheme, host: host, userinfo: nil, port: port}}, opts)
       when scheme in ~w(http https) and is_binary(host) and host != "" and port in 1..65_535 do
    unless opts[:method] in [:get, :head] and bounded?(opts) and opts[:status] in 100..599,
      do: raise(ArgumentError, "invalid HTTP observation options")
  end

  defp validate!(_, _), do: raise(ArgumentError, "expected an HTTP URL without credentials")

  defp bounded?(opts),
    do:
      opts[:timeout] in 1..4_294_967_295 and is_integer(opts[:max_bytes]) and opts[:max_bytes] > 0

  defp fetch(url, opts) do
    {:ok, _} = Application.ensure_all_started(:req)
    limit = opts[:max_bytes]
    start = System.monotonic_time(:microsecond)

    # Build a fresh request so project-wide Req defaults cannot add credentials or retries.
    result =
      Req.Request.new()
      |> Req.Steps.attach()
      |> Req.request(
        url: url,
        method: opts[:method],
        retry: false,
        redirect: false,
        connect_options: [timeout: opts[:timeout]],
        receive_timeout: opts[:timeout],
        raw: true,
        compressed: false,
        decode_body: false,
        into: fn {:data, chunk}, {req, resp} ->
          if byte_size(resp.body) + byte_size(chunk) > limit,
            do: {:halt, {req, %{resp | body: :too_large}}},
            else: {:cont, {req, %{resp | body: resp.body <> chunk}}}
        end
      )

    ms = (System.monotonic_time(:microsecond) - start) / 1000

    case result do
      {:ok, %{body: :too_large}} -> {:error, :too_large}
      {:ok, response} -> {:ok, response, ms}
      {:error, %Req.TransportError{reason: :timeout}} -> {:error, :timeout}
      {:error, _} -> {:error, :request_failed}
    end
  rescue
    _ in [ArgumentError, RuntimeError] -> {:error, :request_failed}
  catch
    :exit, _ -> {:error, :request_failed}
  end
end
