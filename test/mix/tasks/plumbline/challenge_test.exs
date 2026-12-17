defmodule Mix.Tasks.Plumbline.ChallengeTest do
  use ExUnit.Case

  @moduletag :tmp_dir
  @moduletag timeout: 120_000
  @report "cover/plumbline/challenges/pricing.I1.json"

  test "a maintainer can find and close a real gap with one ExUnit proof", %{tmp_dir: dir} do
    {source, proof} = project(dir)
    original = File.read!(source)
    path = Path.join(dir, @report)

    assert {_, 0} = mix(dir, "plumbline.ci")
    refute File.exists?(path)
    assert {diagnosis, 1} = mix(dir, "plumbline.challenge")
    assert diagnosis =~ "4 killed, 1 survived"
    assert diagnosis =~ @report
    assert File.read!(source) == original
    assert {review, 0} = mix(dir, "plumbline.climb")
    assert review =~ "mutant m004"
    assert review =~ "100001"
    first = path |> File.read!() |> JSON.decode!()
    assert first["verified_original"]
    assert first["obligations"]["pricing.I1"]["killed"] == 4
    assert first["tests"]["PricingTest:test the short band"]["unique_kills"] == 4

    body = File.read!(proof)
    check = "assert Pricing.short?(100_000)"
    extra = check <> "\n    refute Pricing.short?(100_001)"
    File.write!(proof, String.replace(body, check, extra))
    assert {stale, 0} = mix(dir, "plumbline.climb")
    assert stale =~ "Stale or invalid"
    assert {fixed, 0} = mix(dir, "plumbline.challenge")
    assert fixed =~ "5 killed, 0 survived"
    assert File.read!(source) == original

    File.write!(
      proof,
      String.replace(body, "@tag obligation:", "@tag :external\n  @tag obligation:")
    )

    assert {blocked, 1} = mix(dir, "plumbline.challenge")
    assert blocked =~ "passing proofs"
    assert {_, 1} = mix(dir, "plumbline.ci")
  end

  defp project(dir) do
    File.mkdir_p!(Path.join(dir, "lib"))
    File.mkdir_p!(Path.join(dir, "test/plumbline/behavior"))

    File.write!(Path.join(dir, "mix.exs"), """
    defmodule Pricing.MixProject do
      use Mix.Project

      def project do
        [app: :pricing, version: "0.1.0", prune_code_paths: false,
         test_ignore_filters: ["test/plumbline/standard.exs"]]
      end
    end
    """)

    File.write!(Path.join(dir, ".plumbline.exs"), """
    [credo: false, plumbline_credo: false, doctor: false, dialyzer: false, coverage: false]
    """)

    File.write!(Path.join(dir, ".formatter.exs"), ~s([inputs: ["lib/*.ex"]]))
    File.write!(Path.join(dir, "test/test_helper.exs"), "ExUnit.start(exclude: [:external])")
    source = Path.join(dir, "lib/pricing.ex")

    File.write!(source, """
    defmodule Pricing do
      def short?(n), do: n <= 100_000
    end
    """)

    File.write!(Path.join(dir, "test/plumbline/standard.exs"), """
    [%Plumbline.Standard.Requirement{
      id: "pricing.I1", boundary: "Pricing.short?/1", must: "The short band ends at 100,000."
    }]
    """)

    proof = Path.join(dir, "test/plumbline/behavior/pricing_test.exs")

    File.write!(proof, """
    defmodule PricingTest do
      use ExUnit.Case

      @tag obligation: "pricing.I1"
      test "the short band" do
        assert Pricing.short?(100_000)
      end
    end
    """)

    {source, proof}
  end

  # Use this checkout's tasks in a fresh VM. This project needs no network or provider.
  defp mix(dir, task) do
    libs = Path.dirname(Application.app_dir(:plumbline))

    System.cmd("mix", [task],
      cd: dir,
      env: [{"ERL_LIBS", libs}, {"PLUMBLINE_BASE_LOCK", nil}],
      stderr_to_stdout: true
    )
  end
end
