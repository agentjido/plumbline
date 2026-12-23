defmodule Plumbline.GitHub.RepairSafetyTest do
  use ExUnit.Case, async: true
  alias Plumbline.GitHub
  alias Plumbline.GitHub.Repair

  @profile %{repository: "org/demo"}
  @repo %{
    "id" => 7,
    "full_name" => "org/demo",
    "visibility" => "public",
    "archived" => false,
    "disabled" => false,
    "permissions" => %{"admin" => true}
  }
  @base "repos/org/demo"
  @path @base <> "/actions/permissions/workflow"
  @ids ~w(demo.actions.pr_approval demo.security.dependabot_alerts)
  @facts %{
    "actions.pr_approval" => true,
    "security.dependabot_alerts" => false,
    "security.push_protection" => false
  }

  defp get(@base), do: Process.get(:repo, @repo)
  defp get(@path), do: %{"can_approve_pull_request_reviews" => Process.get(:approval, true)}
  defp get(@base <> "/vulnerability-alerts"), do: false

  defp run(plan, c, opts) do
    defaults = [allow: @ids, get: &get/1, write: fn _ -> flunk("unexpected write") end]
    Repair.run(c, @profile, plan, Keyword.merge(defaults, opts))
  end

  setup do
    c = Plumbline.assess(GitHub.standard("demo"), @facts)
    %{assessment: c, plan: Repair.plan!(c, @profile, @ids, &get/1)}
  end

  test "invalid selection, missing prerequisites and stale plans cannot write", %{
    assessment: c,
    plan: p
  } do
    for ids <- [
          [],
          @ids ++ @ids,
          ["demo.actions.default_token"],
          ["demo.security.push_protection"]
        ] do
      assert_raise ArgumentError, fn -> Repair.plan!(c, @profile, ids, &get/1) end
    end

    assert_raise ArgumentError, fn -> Repair.plan!(c, %{repository: "../demo"}, @ids, &get/1) end
    assert_raise ArgumentError, fn -> run(p, c, verify_reads: 0) end
    assert {:error, :denied, []} = run(p, c, allow: [])
    assert {:error, :conflict, []} = run(%{p | operations: []}, c, [])
    Process.put(:repo, %{@repo | "id" => 8})
    assert {:error, :conflict, []} = run(p, c, [])
    Process.put(:repo, %{@repo | "archived" => true})
    assert {:error, :unavailable, []} = run(p, c, [])
  end

  test "a passing check cannot authorize an operation when a later reading drifts" do
    assessment = Plumbline.assess(GitHub.standard("demo"), %{"actions.pr_approval" => false})
    assert_raise ArgumentError, fn -> Repair.plan!(assessment, @profile, [hd(@ids)], &get/1) end
  end

  test "malformed readings block the write", %{assessment: c, plan: p} do
    read = fn
      @path -> false
      path -> get(path)
    end

    assert {:error, :unavailable, []} = run(p, c, get: read)
  end

  test "a lost acknowledgement triggers one readback and stops", %{assessment: c, plan: p} do
    write = fn {_, @path, _} ->
      send(self(), :write)
      Process.put(:approval, false)
      {:error, :timeout}
    end

    assert {:error, :ack_lost, [%{kind: "actions"}]} = run(p, c, write: write)
    assert_received :write
    refute_received :write
  end

  test "a change after review stops the operation before the write", %{assessment: c, plan: p} do
    get = fn
      @base ->
        if Process.put(:read, true), do: Map.put(@repo, "id", 100), else: @repo

      path ->
        get(path)
    end

    assert {:error, :conflict, []} = run(p, c, get: get)
  end

  test "uncertain acknowledgement stops all later operations", %{assessment: c, plan: p} do
    write = fn {_, @path, _} ->
      send(self(), :write)
      :ok
    end

    assert {:error, :unverified, []} = run(p, c, write: write, verify_reads: 2)
    assert_received :write
    refute_received :write

    missing = fn _ ->
      Process.put(:repo, nil)
      :ok
    end

    assert {:error, :unverified, []} = run(p, c, write: missing)
  end

  test "only reads retry, and a later failure retains the earlier receipt", %{
    assessment: c,
    plan: p
  } do
    write = fn
      {_, @path, _} ->
        send(self(), :write)
        Process.put(:pending, true)
        :ok

      _ ->
        {:error, :rejected}
    end

    read = fn path ->
      result = get(path)
      if path == @path and Process.delete(:pending), do: Process.put(:approval, false)
      result
    end

    assert {:error, :failed, [%{kind: "actions"}]} =
             run(p, c, get: read, write: write, verify_reads: 2)

    assert_received :write
    refute_received :write
  end
end
