defmodule Plumbline.Plugins.RemoteTest do
  use ExUnit.Case
  alias Plumbline.{Assessment, Config, Project, Recommendation}

  test "one HTTP GET measures status, latency, headers and nested JSON without retaining the body" do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)

    server =
      Task.async(fn ->
        {:ok, client} = :gen_tcp.accept(socket, 3000)
        {:ok, "GET /ok " <> _} = :gen_tcp.recv(client, 0, 3000)

        :gen_tcp.send(
          client,
          "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n" <>
            ~s({"app":{"up":true},"extra":"unused payload"})
        )

        :gen_tcp.close(client)
        :gen_tcp.close(socket)
      end)

    standard =
      Config.standard!("project",
        http: [
          url: "http://127.0.0.1:#{port}/ok",
          latency_ms: 5000,
          headers: [{"content-type", "application/json"}],
          json: [{"app.up", true}]
        ]
      )

    result = Project.assess(standard: standard)
    Task.await(server)
    assert Assessment.met?(result), inspect(result.errors)

    assert Enum.map(result.results, & &1.fact) ==
             ~w(http.status http.latency_ms http.header.content-type http.body.app.up)

    refute inspect(result) =~ "unused payload"
    refute Config.local?(hd(standard.checks))
  end

  test "the request deadline stops a slow reader once for all fields" do
    standard =
      Config.standard!("project", http: [url: "http://127.0.0.1/", timeout: 50, latency_ms: 15])

    owner = self()

    result =
      Project.assess(
        standard: standard,
        http_reader: fn _, _ ->
          send(owner, {:read, self()})

          receive do
            :release -> :ok
          end
        end
      )

    assert_received {:read, reader}
    ref = Process.monitor(reader)
    assert_receive {:DOWN, ^ref, :process, ^reader, _}
    refute_received {:read, _}
    assert result.errors == %{"http.status" => :timeout, "http.latency_ms" => :timeout}
  end

  test "HTTP error responses, missing fields, invalid JSON and timeouts remain distinct" do
    standard =
      Config.standard!("project",
        http: [
          name: :health,
          url: "https://example.invalid",
          headers: [{"x-cache", "hit"}],
          json: [{"ready", true}]
        ]
      )

    read = fn _, _ -> {:ok, Req.Response.new(status: 503, body: "bad"), 10} end
    result = Project.assess(standard: standard, http_reader: read)

    assert [
             %{status: :drift, actual: 503},
             %{reason: :missing_evidence},
             %{reason: :collection_error}
           ] = result.results

    assert result.errors == %{"http.health.body.ready" => :invalid_json}
    assert [first | _] = Recommendation.gaps(result, standard, nil)
    assert first["verify"] == ~w(mix plumbline --only http.health.status)
    timeout = Project.assess(standard: standard, http_reader: fn _, _ -> {:error, :timeout} end)
    assert Map.values(timeout.errors) == [:timeout, :timeout, :timeout]

    for opts <- [
          [url: "https://u:p@example.invalid"],
          [url: "file:///tmp/file"],
          [url: "https://example.invalid", method: :post],
          [url: "https://example.invalid", headers: [{"set-cookie", "x"}]]
        ] do
      assert_raise ArgumentError, fn -> Config.standard!("project", http: opts) end
    end
  end

  test "GitHub reads each resource once and keeps API failures local to that resource" do
    standard = Config.standard!("project", github: [repo: "org/project", only: :all])

    read = fn "repos/org/project" <> path ->
      send(self(), {:read, path})
      response(path)
    end

    result = Project.assess(standard: standard, reader: read)
    refute Assessment.passed?(result)
    assert_received {:read, ""}
    refute_received {:read, ""}

    for path <- [
          "/actions/permissions/workflow",
          "/branches/develop/protection",
          "/releases/latest"
        ] do
      assert_received {:read, ^path}
      refute_received {:read, ^path}
    end

    rows = Map.new(result.results, &{&1.fact, &1.status})
    assert rows["github.access.no_write_keys"] == :drift
    assert rows["github.actions.pr_approval"] == :met
    assert rows["github.release.version_match"] == :met
    assert rows["github.branch.pr_required"] == :unknown
    assert rows["github.security.push_protection"] == :drift
    assert rows["github.ci.main_run"] == :met
    refute inspect(result) =~ "private payload"

    subset = Config.focus!(standard, "actions.default_token")

    assert Assessment.met?(
             Project.assess(
               standard: subset,
               reader: fn
                 "repos/org/project" ->
                   {:ok, %{}}

                 "repos/org/project/actions/permissions/workflow" ->
                   {:ok, %{"default_workflow_permissions" => "read"}}
               end
             )
           )
  end

  defp response(""),
    do:
      {:ok,
       %{
         "default_branch" => "develop",
         "description" => "Package",
         "license" => %{"spdx_id" => "MIT"},
         "topics" => ["elixir"],
         "has_issues" => true,
         "delete_branch_on_merge" => true,
         "allow_squash_merge" => true,
         "security_and_analysis" => %{
           "secret_scanning_push_protection" => %{"status" => "disabled"}
         }
       }}

  @sha String.duplicate("b", 40)
  defp response("/branches/develop"),
    do: {:ok, %{"protected" => true, "name" => "develop", "commit" => %{"sha" => @sha}}}

  defp response("/contents/mix.exs?ref=" <> @sha) do
    mix = "defmodule Package do\n  def project, do: [version: \"1.2.3\"]\nend"
    {:ok, %{"encoding" => "base64", "content" => Base.encode64(mix)}}
  end

  defp response("/branches/develop/protection"), do: {:error, :timeout}

  defp response("/actions/permissions/workflow"),
    do:
      {:ok,
       %{"default_workflow_permissions" => "read", "can_approve_pull_request_reviews" => false}}

  defp response("/actions/workflows/ci.yml/runs?" <> _),
    do:
      {:ok,
       %{
         "workflow_runs" => [
           %{
             "conclusion" => "success",
             "head_sha" => @sha,
             "head_branch" => "develop",
             "event" => "push",
             "path" => ".github/workflows/ci.yml",
             "status" => "completed"
           }
         ]
       }}

  defp response("/actions/workflows/" <> _), do: {:ok, %{"state" => "active"}}

  defp response("/releases/latest"),
    do:
      {:ok,
       %{
         "draft" => false,
         "prerelease" => false,
         "published_at" => "2026",
         "tag_name" => "v1.2.3"
       }}

  defp response("/keys"), do: {:ok, [%{"read_only" => false, "key" => "private payload"}]}
  defp response("/actions/runners"), do: {:ok, %{"total_count" => 0}}
  defp response("/collaborators" <> _), do: {:ok, []}
  defp response("/hooks"), do: {:ok, []}
  defp response(_), do: {:ok, %{"enabled" => true}}

  test "multiple header values and non-scalar JSON cannot satisfy a scalar check" do
    standard =
      Config.standard!("project",
        http: [
          url: "https://example.invalid",
          headers: [{"x-cache", "hit"}],
          json: [{"app", "ready"}, {"app.id.name", "demo"}]
        ]
      )

    response =
      Req.Response.new(
        headers: [{"x-cache", "hit"}, {"x-cache", "miss"}],
        body: ~s({"app":{"id":1}})
      )

    result = Project.assess(standard: standard, http_reader: fn _, _ -> {:ok, response, 1} end)
    assert result.errors == %{"http.header.x-cache" => :ambiguous_header}
    assert Enum.map(result.results, & &1.status) == [:met, :unknown, :unknown, :unknown]
  end
end
