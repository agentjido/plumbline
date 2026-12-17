defmodule Plumbline.CatalogTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias Plumbline.Catalog
  alias Plumbline.Contract.Spec
  alias Plumbline.Executor
  alias Plumbline.Plan
  alias Plumbline.Plugin
  alias Plumbline.Plugins
  alias Plumbline.Standards

  @moduletag :tmp_dir

  test "each enabled provider produces one ordered command", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      File.touch!(".formatter.exs")
      File.touch!("mix.lock")

      File.write!(".plumbline.exs", """
      [inventory: true, package_rules: true, ex_dna: true, covenant: true, reach: true,
       components: [enabled: true, required: ["probe"]]]
      """)

      plan = Plan.current()
      checks = Plan.executions(plan)

      assert Enum.map(checks, & &1.id) ==
               ~w(compile format deps.unlock xref credo plumbline_credo coverage doctor plumbline.package_rules plumbline.inventory dialyzer ex_dna reach.check components obligations)

      for {key, _, %Spec{}} <- plan do
        assert Catalog.provider(key) |> Code.ensure_loaded?()

        assert Plugin in List.flatten(
                 Keyword.get_values(Catalog.provider(key).__info__(:attributes), :behaviour)
               )

        assert Enum.count(checks, &(&1.id == Standards.task(key))) == 1
      end

      assert length(Enum.uniq_by(plan, &Catalog.provider(elem(&1, 0)))) == 14
      assert length(plan) == length(checks)

      bindings = Map.new(plan, fn {key, _, _} -> {Standards.task(key), Catalog.provider(key)} end)

      for %{id: id, spec: %Spec{} = spec, provider: provider} <- checks do
        assert provider == Map.fetch!(bindings, id)
        assert Spec.validate!(spec, provider) == spec
      end

      assert %{provider: Plugins.Practice, spec: %{settings: %{required: ["probe"]}}} =
               Enum.find(checks, &(&1.id == "components"))

      assert %{id: "obligations", provider: Plugins.Practice} = List.last(checks)

      assert Standards.owner("plumbline_credo") == :readable
    end)
  end

  test "Doctor results stay separate during simultaneous runs and are removed on failure", %{
    tmp_dir: dir
  } do
    File.cd!(dir, fn ->
      check = Enum.find(Plan.executions(Plan.current()), &(&1.id == "doctor"))
      parent = self()

      tasks =
        for name <- ["A", "B"] do
          Task.async(fn ->
            Executor.run(check, fn _, _, opts ->
              path = Map.fetch!(Map.new(opts[:env]), "PLUMBLINE_DOCTOR_RUN")
              File.write!(path, JSON.encode!(["Repair #{name}"]))
              send(parent, {:written, path})

              receive do
                :resume -> {"", 3}
              end
            end)
          end)
        end

      assert_receive {:written, first}, 2_000
      assert_receive {:written, second}, 2_000
      assert first != second and File.regular?(first) and File.regular?(second)
      Enum.each(tasks, &send(&1.pid, :resume))

      assert [
               %{exit_code: 3, findings: [%{"message" => "Repair A"}]},
               %{exit_code: 3, findings: [%{"message" => "Repair B"}]}
             ] = Task.await_many(tasks)

      refute File.exists?(first)
      refute File.exists?(second)

      message =
        capture_io(:stderr, fn ->
          assert %{exit_code: 1} =
                   Executor.run(check, fn _, _, opts ->
                     path = Map.fetch!(Map.new(opts[:env]), "PLUMBLINE_DOCTOR_RUN")
                     File.write!(path, "malformed")
                     {"", 0}
                   end)
        end)

      assert message =~ "doctor: Invalid Doctor findings"
      assert Path.wildcard("cover/.plumbline-*.json") == []
    end)
  end
end
