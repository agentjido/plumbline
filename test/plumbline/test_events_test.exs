defmodule Plumbline.TestEventsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Plumbline.TestEvents
  alias Plumbline.TestEvents.All

  test "scenario tags do not change test identity or turn skipped cases into failures" do
    for {state, status} <- [
          {nil, "pass"},
          {{:skipped, "later"}, "skip"},
          {{:excluded, "live"}, "excluded"}
        ] do
      row = record(state, %{obligation: "I1", scenario: "outer-key"})
      assert row["id"] == "Demo.test lookup"
      assert row["status"] == status
      assert row["obligation"] == "I1"
      assert row["scenario"] == "outer-key"
      refute Map.has_key?(row, "failure")
    end
  end

  test "absent and malformed tags cannot supply a scenario or break the event stream" do
    refute Map.has_key?(record(nil), "scenario")

    for id <- [nil, "", " ", " padded", :example, 42, %{}, ["example"], <<255>>] do
      refute Map.has_key?(record(nil, %{scenario: id}), "scenario")
    end

    assert record(nil, %{obligation: %{}})["obligation"] == ""
    assert record(nil, %{obligation: <<255>>})["obligation"] == ""
  end

  test "only assertion failures count as assertions and no error text is published" do
    assertion = {:error, %ExUnit.AssertionError{message: "Public API changed for secret"}, []}
    exception = {:error, %RuntimeError{message: "secret"}, []}

    for {errors, failure} <- [
          {[assertion], "assertion"},
          {[assertion, assertion], "assertion"},
          {[exception], "exception"},
          {[assertion, exception], "exception"},
          {[{:exit, :secret, []}], "exception"},
          {[], "exception"}
        ] do
      row = record({:failed, errors}, %{scenario: "outer-key"})
      assert %{"status" => "fail", "failure" => ^failure, "scenario" => "outer-key"} = row
    end

    assert %{"status" => "unverified", "failure" => "invalid"} = record({:invalid, :secret})
  end

  test "the ordinary formatter still emits the API diff and omits excluded cases" do
    message = "Public API changed for Demo"
    state = {:failed, [{:error, %ExUnit.AssertionError{message: message}, []}]}

    output =
      capture_io(fn ->
        TestEvents.handle_cast(event({:excluded, "live"}, %{}), nil)
        TestEvents.handle_cast(event(state, %{scenario: "outer-key"}), nil)
      end)

    assert "PLUMBLINE_TEST " <> json = output
    row = JSON.decode!(json)
    assert row["diff"] == message
    refute Map.has_key?(row, "scenario")
    refute Map.has_key?(row, "failure")
  end

  defp record(state, tags \\ %{}) do
    output =
      capture_io(fn ->
        {:noreply, 1} = All.handle_cast(event(state, tags), 0)
        All.handle_cast({:suite_finished, %{}}, 1)
      end)

    refute output =~ "secret"

    assert ["PLUMBLINE_TEST " <> json, "PLUMBLINE_SUITE 1"] =
             String.split(output, "\n", trim: true)

    JSON.decode!(json)
  end

  defp event(state, tags) do
    tags = Map.merge(%{file: "test/example.exs", line: 7}, tags)
    {:test_finished, %ExUnit.Test{module: Demo, name: :"test lookup", state: state, tags: tags}}
  end
end
