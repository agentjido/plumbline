defmodule Plumbline.Plugins.LLM.CodexTest do
  use ExUnit.Case
  alias Plumbline.Plugins.LLM.{Codex, Sandbox, Specs, Workspace}
  @moduletag :tmp_dir

  @edit %{path: "lib/nested/value.ex", content: "defmodule Value do\nend"}
  @usage %{input_tokens: 100, output_tokens: 12, cached_input_tokens: 25}

  defp stream(reply, items \\ [], usage \\ @usage) do
    events =
      Enum.concat([
        [%{type: "thread.started"}, %{type: "turn.started"}],
        items,
        [
          %{type: "item.completed", item: %{type: "agent_message", text: JSON.encode!(reply)}},
          %{type: "turn.completed", usage: usage}
        ]
      ])

    Enum.map_join(events, "\n", &JSON.encode!/1) <> "\n"
  end

  test "one complete turn applies only the final structured answer", %{tmp_dir: dir} do
    extra = [
      %{type: "item.completed", item: %{type: "reasoning"}},
      %{type: "item.completed", item: %{type: "agent_message", text: "Working"}}
    ]

    body = stream(%{files: [@edit]}, extra, Map.put(@usage, :private, "sensitive"))
    assert {:ok, result} = Codex.apply_result(dir, body, 0)
    assert result.output_sha256 == Specs.sha(body)

    assert result.usage == %{
             "input_tokens" => 100,
             "output_tokens" => 12,
             "cached_input_tokens" => 25
           }

    assert File.read!(Path.join(dir, @edit.path)) == @edit.content <> "\n"
  end

  test "a writer can decline an ambiguous rule without editing", %{tmp_dir: dir} do
    assert {:error, :no_proposal} = Codex.apply_result(dir, stream(%{files: []}), 0)
    assert File.ls!(dir) == []
  end

  test "malformed, failed, oversized, multi-turn and tool streams cannot edit", %{tmp_dir: dir} do
    data = %{files: [@edit]}
    good = stream(data)

    for output <- [
          "",
          "garbage\n" <> good,
          good <> <<255>>,
          good <> good,
          String.duplicate("x", 1_048_577),
          String.replace(good, "turn.completed", "turn.failed"),
          good |> String.split("\n") |> Enum.take(3) |> Enum.join("\n"),
          stream(data, [%{type: "error"}]),
          stream(data, [%{type: "item.completed", item: %{type: "command_execution"}}]),
          stream(data, [], nil),
          stream(data, [], %{}),
          stream(data, [], %{@usage | input_tokens: -1}),
          stream(%{files: nil}),
          stream(%{files: [@edit], other: true}),
          stream("text")
        ] do
      assert {:error, :invalid_output} = Codex.apply_result(dir, output, 0)
    end

    assert {:error, "Codex exited with status 9"} = Codex.apply_result(dir, good, 9)
    assert [] == File.ls!(dir)
  end

  test "rejects the entire proposal before writing any invalid path or content", %{tmp_dir: dir} do
    bad_paths = [
      "test/value.ex",
      "/lib/a.ex",
      "../lib/a.ex",
      "lib/../test/a.ex",
      "lib/a.exs",
      "lib//value.ex",
      "lib/.hidden.ex",
      "lib/a.ex\n",
      "lib/a\\b.ex",
      "lib/Nested/value.ex",
      @edit.path,
      nil
    ]

    invalid = [
      nil,
      %{},
      Map.put(@edit, :other, true),
      %{path: "lib/a.ex", content: 1},
      %{path: "lib/a.ex", content: "  "}
    ]

    for bad <- invalid ++ Enum.map(bad_paths, &%{@edit | path: &1}) do
      assert {:error, :protected_edit} =
               Codex.apply_result(dir, stream(%{files: [@edit, bad]}), 0)
    end

    assert [] == File.ls!(dir)
  end

  test "links cannot redirect model changes", %{tmp_dir: dir} do
    File.mkdir!(Path.join(dir, "target"))
    File.ln_s!("target", Path.join(dir, "lib"))

    assert_raise ArgumentError, ~r/Unsafe path/, fn ->
      Codex.apply_result(dir, stream(%{files: [@edit]}), 0)
    end

    assert [] == File.ls!(Path.join(dir, "target"))
  end

  test "binds only selected context, in stable order, to the actual prompt", %{tmp_dir: dir} do
    included = ~w(lib/a.ex test/support/setup.ex test/plumbline/contracts/one/01.exs)

    for file <-
          included ++
            ~w(config/private.exs lib/ignored.txt test/hidden_test.exs test/plumbline/contracts/two/01.exs test/plumbline/contracts/one/private.exs) do
      path = Path.join(dir, file)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, file)
    end

    files = Workspace.source(dir)

    prompt =
      Codex.prepare(%{prompt: "intent"}, dir, files, ["test/plumbline/contracts/one/01.exs"])

    assert Enum.sort(Map.keys(prompt.context)) == Enum.sort(included)
    assert prompt.prompt_sha256 == Specs.sha(prompt.prompt)
    assert prompt.prompt =~ "intent\n--- lib/a.ex ---"
    refute prompt.prompt =~ "private"
    refute prompt.prompt =~ "two/01.exs"

    assert_raise ArgumentError, ~r/exceeds/, fn ->
      Codex.prepare(%{prompt: String.duplicate("x", prompt.budget_bytes)}, dir, files, [
        "test/plumbline/contracts/one/01.exs"
      ])
    end

    File.write!(Path.join(dir, "lib/a.ex"), "different")

    assert_raise ArgumentError, ~r/changed/, fn ->
      Codex.prepare(%{prompt: "intent"}, dir, files, ["test/plumbline/contracts/one/01.exs"])
    end
  end

  if :os.type() != {:unix, :darwin} do
    test "live execution fails closed without a supported sandbox" do
      assert_raise ArgumentError, ~r/sandbox-exec/, &Sandbox.available!/0
    end
  else
    test "sandbox denies writes outside the verification copy", %{tmp_dir: dir} do
      env = [{"MIX_DEPS_PATH", Path.join(dir, "deps")}]
      out = Path.join(dir, "out")
      File.mkdir!(out)

      File.cd!(dir, fn ->
        assert {_, 0} = Sandbox.verify(out, "/bin/sh", ["-c", "echo ok > local"], env)

        assert {_, code} =
                 Sandbox.verify(
                   out,
                   "/bin/sh",
                   ["-c", "echo no > ../outside-#{Path.basename(dir)}"],
                   env
                 )

        assert code != 0
        File.mkdir!("test")
        File.write!("test/proof.exs", "original")

        assert {_, denied} =
                 Sandbox.verify(out, "/bin/sh", ["-c", "echo edit > test/proof.exs"], env)

        assert denied != 0
        assert File.read!("test/proof.exs") == "original"

        File.mkdir!("checks")
        File.write!("checks/verify.exs", "original")

        assert {_, protected} =
                 Sandbox.verify(out, "/bin/sh", ["-c", "echo edit > checks/verify.exs"], env)

        assert protected != 0
        assert File.read!("checks/verify.exs") == "original"
      end)
    end
  end
end
