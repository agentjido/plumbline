defmodule Plumbline.EvidenceTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  alias Plumbline.Evidence
  alias Plumbline.Plan

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    previous = File.cwd!()
    File.cd!(dir)
    on_exit(fn -> File.cd!(previous) end)
    File.touch!("mix.lock")
    File.write!(".formatter.exs", ~s([inputs: ["sample.exs"]]))
    File.write!("sample.exs", "x = 1\n")
    :ok
  end

  test "changes to formatter inputs outside standard directories block proposals" do
    record()
    File.write!("sample.exs", "x=1\n")
    assert_stale()
    File.write!("sample.exs", "x = 1\n")
    assert Plumbline.report().state == :measured
    File.rm!("sample.exs")
    assert_stale()
  end

  test "literal word lists use Elixir string escapes and modifiers" do
    for words <- [~S|~w(\x73ample.exs)|, "~W(sample.exs)s"] do
      File.write!(".formatter.exs", "[inputs: #{words}]")
      File.write!("sample.exs", "x = 1\n")
      record()
      File.write!("sample.exs", "x=1\n")
      assert_stale()
    end
  end

  test "subdirectory formatters track new files and respect exclusions without running code" do
    File.write!(".formatter.exs", """
    File.touch!("should-not-run")
    [subdirectories: ["apps/*"]]
    """)

    File.mkdir_p!("apps/demo")
    File.write!("apps/demo/.formatter.exs", ~s([inputs: ["*.ex"], excludes: ["ignored.ex"]]))
    record()
    File.touch!("apps/demo/ignored.ex")
    assert Plumbline.report().state == :measured
    File.touch!("apps/demo/new.ex")
    assert_stale()
    refute File.exists?("should-not-run")
  end

  test "dynamic input selectors cannot produce a reusable pass or execute on read" do
    File.write!(".formatter.exs", """
    File.touch!("unexpected")
    [inputs: Path.wildcard("*.exs")]
    """)

    assert capture_io(:stderr, fn ->
             key = Evidence.fingerprint(Plan.current())
             Evidence.save(key, [], 96.0)
             assert_stale()
           end) =~ "Cannot reuse results"

    refute File.exists?("unexpected")
    File.write!(".plumbline.exs", "[format: false]")
    Evidence.save(Evidence.fingerprint(Plan.current()), [], 96.0)
    assert Plumbline.report().state == :measured
    refute File.exists?("unexpected")
  end

  test "both component checks track linked pages as literal paths" do
    path = "docs/other/page[1].md"
    File.mkdir_p!("docs/other")
    File.write!("components.md", "| [Probe](#{path}) | Owns this page |")

    for key <- [:components, :inventory] do
      File.write!(".plumbline.exs", "[#{key}: true]")
      File.write!(path, "# Probe")
      record()
      File.write!(path, "")
      assert_stale()
      File.rm!(path)
      assert_stale()
    end
  end

  test "old and unknown evidence formats cannot support a lock proposal" do
    record()
    path = "cover/plumbline-run.json"
    saved = path |> File.read!() |> JSON.decode!()

    for legacy <- [Map.delete(saved, "version"), Map.put(saved, "version", 999)] do
      File.write!(path, JSON.encode!(legacy))
      assert Plumbline.report().state == :unmeasured
      assert {:error, _} = Plumbline.climb(propose: true)
    end
  end

  defp record do
    Evidence.save(Evidence.fingerprint(Plan.current()), [], 96.0)
    assert {:ok, _} = Plumbline.climb(propose: true)
  end

  defp assert_stale do
    report = Plumbline.report()
    assert report.state == :stale
    assert report.measured == nil
    assert {:error, _} = Plumbline.climb(propose: true)
  end
end
