defmodule Plumbline.ReleaseWorkflowTest do
  # Runs the real publish step from release.yml against fake gh, curl and mix
  # commands. The Hex output and release record copy the v1.0.0-rc.2 run.
  use ExUnit.Case, async: true
  alias Plumbline.Plugins.GitHub.{BranchRelease, Document}

  @moduletag :tmp_dir
  @sha String.duplicate("a", 40)
  @package "c605a871b3cf2fcc9ab68bcf24504cfa6325e15b51e9132e312244881fab197f"
  @docs "3cb82562b45571e1879fed8bc84f1fb9e2c5dedcb158b4e31a269a57769a12f4"
  @approval "https://hex.pm/dashboard/staged-releases/hexpm/plumbline/1.0.0-rc.2"

  @staged """
  Publishing package...
  [#######################  ] 95%

  Package staged for approval at #{@approval} (expires at 2026-12-31T17:42:34Z)
  Package SHA-256: #{@package}
  Publishing docs...
  [######################## ] 97%

  Documentation staged for approval at #{@approval} (expires at 2026-12-31T17:42:34Z)
  Documentation SHA-256: #{@docs}
  [#########################] 100%
  """

  @published """
  Publishing package...
  Package published to https://hex.pm/packages/plumbline/1.0.0-rc.2 (#{@package})
  Publishing docs...
  Docs published to https://hexdocs.pm/plumbline/1.0.0-rc.2
  """

  test "the workflow keeps its guarded jobs and order of checks" do
    workflow = Document.read(File.read!(".github/workflows/release.yml"))
    assert BranchRelease.compatible?(workflow, File.read!(".github/scripts/verify-release.sh"))
    assert workflow["jobs"]["publish"]["environment"] == "hex"
  end

  test "an immediate publication creates the release once", %{tmp_dir: dir} do
    stub(dir, publish: {@published, 0, :public})

    assert {_, 0} = publish(dir)

    assert [%{"draft" => false, "prerelease" => true, "body" => "Generated notes"}] =
             releases(dir)

    assert {output, 0} = publish(dir)
    assert output =~ "already exists"
    assert uploads(dir) == 1
    assert length(releases(dir)) == 1
  end

  test "a staged upload waits for approval and completes on a later run", %{tmp_dir: dir} do
    stub(dir, publish: {@staged, 0, :staged})

    assert {output, 0} = publish(dir)
    assert output =~ "::warning::Hex staged plumbline 1.0.0-rc.2"
    summary = File.read!(Path.join(dir, "summary"))
    for text <- [@approval, "2026-12-31T17:42:34Z", @package, @docs], do: assert(summary =~ text)
    assert [%{"draft" => true}] = releases(dir)

    assert {_, 0} = publish(dir)
    assert [%{"draft" => true}] = releases(dir)

    approve(dir)
    assert {_, 0} = publish(dir)
    assert [%{"draft" => false, "prerelease" => true, "name" => "v1.0.0-rc.2"}] = releases(dir)

    assert {output, 0} = publish(dir)
    assert output =~ "already exists"
    assert uploads(dir) == 1
    assert length(releases(dir)) == 1
  end

  test "failed and expired uploads stop without another upload or a release", %{tmp_dir: dir} do
    stub(dir, publish: {"Publishing failed\n", 1, :none})
    assert {output, 1} = publish(dir)
    assert output =~ "exited 1"
    assert {output, 1} = publish(dir)
    assert output =~ ~s("state":"failed")
    assert uploads(dir) == 1
    assert [%{"draft" => true}] = releases(dir)

    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    stub(dir, publish: {@staged, 0, :staged})
    assert {_, 0} = publish(dir)
    assert {output, 1} = publish(dir, now: "2027-01-01T00:00:00Z")
    assert output =~ "expired at 2026-12-31T17:42:34Z"
    assert uploads(dir) == 1
    assert [%{"draft" => true}] = releases(dir)
  end

  test "a checksum, docs or tag mismatch stops before the release", %{tmp_dir: dir} do
    for {change, message} <- [
          {&File.write!(Path.join(&1, "build_checksum"), String.duplicate("b", 64)),
           "differs from the tagged build"},
          {&File.write!(Path.join(&1, "hex.json"), hex_release(has_docs: false)),
           "HexDocs does not serve"},
          {&File.rm!(Path.join(&1, "docs_ok")), "HexDocs does not serve"},
          {&File.write!(Path.join(&1, "tag_sha"), String.duplicate("c", 40)), "points to"},
          {&rebuild(&1, String.duplicate("d", 64)), "differs from the staged package"}
        ] do
      File.rm_rf!(dir)
      File.mkdir_p!(dir)
      stub(dir, publish: {@staged, 0, :staged})
      assert {_, 0} = publish(dir)
      approve(dir)
      change.(dir)
      assert {output, 1} = publish(dir)
      assert output =~ message
      assert [%{"draft" => true}] = releases(dir)
    end
  end

  # Hex and the tagged build agree with each other but not with the staged upload.
  defp rebuild(dir, checksum) do
    File.write!(Path.join(dir, "hex.json"), hex_release(checksum: checksum))
    File.write!(Path.join(dir, "build_checksum"), checksum)
  end

  defp publish(dir, opts \\ []) do
    workflow = Document.read(File.read!(".github/workflows/release.yml"))

    [step] =
      for %{"run" => run} = step <- workflow["jobs"]["publish"]["steps"],
          run =~ "hex-release.sh plan",
          do: step

    now = DateTime.to_unix(elem(DateTime.from_iso8601(opts[:now] || "2026-12-25T00:00:00Z"), 1))

    env = [
      {"PATH", Path.join(dir, "bin") <> ":" <> System.get_env("PATH")},
      {"STUB_DIR", dir},
      {"TAG_NAME", "v1.0.0-rc.2"},
      {"GITHUB_REPOSITORY", "agentjido/plumbline"},
      {"GITHUB_SHA", @sha},
      {"GITHUB_STEP_SUMMARY", Path.join(dir, "summary")},
      {"RUNNER_TEMP", dir},
      {"HEX_API_KEY", "secret"},
      {"GH_TOKEN", "token"},
      {"NOW", to_string(now)},
      {"DOCS_ATTEMPTS", "1"},
      {"DOCS_DELAY", "0"}
    ]

    System.cmd("bash", ["-c", step["run"]], env: env, stderr_to_stdout: true)
  end

  defp approve(dir) do
    File.write!(Path.join(dir, "hex.json"), hex_release())
    File.write!(Path.join(dir, "docs_ok"), "")
  end

  defp releases(dir), do: JSON.decode!(File.read!(Path.join(dir, "releases.json")))

  defp uploads(dir),
    do:
      dir
      |> Path.join("calls")
      |> File.read!()
      |> String.split("\n")
      |> Enum.count(&(&1 == "mix hex.publish --yes"))

  defp hex_release(fields \\ []) do
    JSON.encode!(%{
      version: "1.0.0-rc.2",
      checksum: Keyword.get(fields, :checksum, @package),
      has_docs: Keyword.get(fields, :has_docs, true),
      docs_html_url: "https://plumbline.hexdocs.pm/1.0.0-rc.2/"
    })
  end

  defp stub(dir, publish: {output, status, effect}) do
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    File.write!(Path.join(dir, "releases.json"), "[]")
    File.write!(Path.join(dir, "tag_sha"), @sha)
    File.write!(Path.join(dir, "build_checksum"), @package)
    File.write!(Path.join(dir, "calls"), "")
    File.write!(Path.join(dir, "publish_output"), output)
    File.write!(Path.join(dir, "publish_status"), to_string(status))
    if effect == :public, do: File.write!(Path.join(dir, "on_publish"), hex_release())

    script(bin, "mix", ~S"""
    echo "mix $*" >>"$STUB_DIR/calls"
    case "$*" in
      "hex.build") echo "Package checksum: $(cat "$STUB_DIR/build_checksum")" ;;
      "hex.publish --yes")
        cat "$STUB_DIR/publish_output"
        if [ -f "$STUB_DIR/on_publish" ]; then
          cp "$STUB_DIR/on_publish" "$STUB_DIR/hex.json"
          touch "$STUB_DIR/docs_ok"
        fi
        exit "$(cat "$STUB_DIR/publish_status")" ;;
      *) exit 1 ;;
    esac
    """)

    script(bin, "curl", ~S"""
    echo "curl $*" >>"$STUB_DIR/calls"
    if [[ " $* " == *" -w "* ]]; then
      prev=""; for arg in "$@"; do [ "$prev" = -o ] && out=$arg; prev=$arg; done
      if [ -f "$STUB_DIR/hex.json" ]; then cp "$STUB_DIR/hex.json" "$out"; printf 200
      else echo '{"status":404}' >"$out"; printf 404; fi
    else
      [ -f "$STUB_DIR/docs_ok" ] || exit 22
    fi
    """)

    script(bin, "gh", ~S"""
    echo "gh $*" >>"$STUB_DIR/calls"
    [ "$1" = api ] || exit 1
    shift
    method=GET path="" filter="" obj='{}'
    while [ $# -gt 0 ]; do
      case "$1" in
        --method) method=$2; shift 2 ;;
        --paginate) shift ;;
        --jq) filter=$2; shift 2 ;;
        -f) obj=$(jq -c --arg k "${2%%=*}" --arg v "${2#*=}" '.[$k] = $v' <<<"$obj"); shift 2 ;;
        -F) obj=$(jq -c --arg k "${2%%=*}" --argjson v "${2#*=}" '.[$k] = $v' <<<"$obj"); shift 2 ;;
        *) path=$1; shift ;;
      esac
    done
    out() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }
    store="$STUB_DIR/releases.json"
    case "$method $path" in
      "GET repos/agentjido/plumbline/releases?per_page=100") out <"$store" ;;
      "POST repos/agentjido/plumbline/releases/generate-notes") echo '{"body":"Generated notes"}' | out ;;
      "POST repos/agentjido/plumbline/releases")
        jq -c --argjson o "$obj" '. + [{id: (length + 1), draft: false, prerelease: false} + $o]' "$store" >"$store.new"
        mv "$store.new" "$store"; echo '{}' | out ;;
      "PATCH repos/agentjido/plumbline/releases/"*)
        jq -c --argjson id "${path##*/}" --argjson o "$obj" 'map(if .id == $id then . + $o else . end)' "$store" >"$store.new"
        mv "$store.new" "$store"; echo '{}' | out ;;
      "GET repos/agentjido/plumbline/git/ref/tags/v1.0.0-rc.2")
        jq -n --arg sha "$(cat "$STUB_DIR/tag_sha")" '{object: {sha: $sha}}' | out ;;
      *) echo "unexpected gh $method $path" >&2; exit 1 ;;
    esac
    """)
  end

  defp script(bin, name, body) do
    path = Path.join(bin, name)
    File.write!(path, "#!/usr/bin/env bash\nset -euo pipefail\n" <> body)
    File.chmod!(path, 0o755)
  end
end
