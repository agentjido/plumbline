defmodule Plumbline.Mutation.Strength do
  @moduledoc """
  Describe what passing named proofs detected. A surviving change belongs to
  the group. Only an observed test failure earns credit for a specific case.
  """

  alias Plumbline.Contract.Observation
  alias Plumbline.Evidence
  alias Plumbline.Mutation.{Reports, Subject}
  alias Plumbline.Plugins.Obligations

  @doc "Read current challenges without running any tests or changing the CI verdict."
  @spec assess(map()) :: [map()]
  def assess(
        %{
          state: :measured,
          failures: [],
          observations: %{"obligations" => %{exit_code: 0, cases: cases}}
        } = report
      ) do
    {_, _, %{settings: %{scope: scope}}} = List.keyfind(report.plan, :obligations, 0)
    fingerprint = Evidence.fingerprint(report.plan)

    for entry <- Obligations.entries(scope),
        entry.cases,
        rows = Enum.filter(cases, &(&1["obligation"] == entry.id)),
        rows != [] do
      base = %{obligation: entry.id, protected: report.behavior.status == :protected}

      case Reports.current(entry.id, fingerprint) do
        {:ok, matrix} ->
          measure(base, scope, rows, matrix) || unavailable(base, entry.modules, :unverified)

        status ->
          unavailable(base, entry.modules, status)
      end
    end
  end

  def assess(_), do: []

  defp unavailable(base, [], status) do
    Map.merge(base, %{
      status: status,
      needs_module: true,
      action: :select_module,
      command_prefix: ["mix", "plumbline.challenge", base.obligation, "--module"],
      message:
        "Find the module in the tagged test. Run mix plumbline.challenge #{base.obligation} --module MODULE."
    })
  end

  defp unavailable(base, _, status),
    do: Map.merge(base, %{status: status, action: :challenge, run: command(base.obligation, [])})

  defp measure(base, scope, rows, matrix) do
    opts = options(matrix)
    [group] = Subject.select!(scope, %Observation{cases: rows}, [base.obligation], opts)

    with :ok <- Reports.validate(matrix, group),
         true <- valid_kills?(matrix),
         %{"challenge_set" => key} when is_binary(key) <- matrix do
      counts = matrix["summary"]

      survivor =
        Enum.find(matrix["survivors"], &(&1["sort"] == nil and &1["verdict"] == "survived"))

      Map.merge(base, %{
        status: :measured,
        scope: if(group["limited"], do: :module, else: :complete),
        modules: group["modules"],
        challenge_set: key,
        cases: credits(rows, matrix),
        killed: counts["killed"],
        survived: counts["survived"],
        timeouts: counts["timeouts"],
        invalid: counts["invalid"],
        survivor: survivor,
        problems: length(matrix["problems"]),
        run: command(base.obligation, opts)
      })
    else
      _ -> nil
    end
  end

  defp options(matrix) do
    modules = for mod <- get_in(matrix, ["selection", "modules"]) || [], do: {:module, mod}
    callers = for path <- matrix["callers"], do: {:caller, path}
    macros = if matrix["macros"], do: [macros: true], else: []
    seed = if matrix["seed"] == 0, do: [], else: [seed: matrix["seed"]]
    timeout = if matrix["timeout_ms"] == 3000, do: [], else: [timeout: matrix["timeout_ms"]]
    modules ++ macros ++ callers ++ seed ++ timeout
  end

  defp command(id, opts) do
    args =
      Enum.flat_map(opts, fn
        {:macros, true} -> ["--macros"]
        {key, value} -> ["--#{key}", to_string(value)]
      end)

    ["mix", "plumbline.challenge", id | args]
  end

  defp valid_kills?(matrix) do
    Enum.all?(matrix["mutants"], fn m ->
      by = m["killed_by"]

      killed = m["verdict"] == "killed"

      is_list(by) and Enum.any?(by) == killed and
        Enum.all?(by, &Map.has_key?(matrix["tests"], &1))
    end)
  end

  defp credits(rows, matrix) do
    tests = Map.new(matrix["tests"], fn {key, t} -> {t["module"] <> "." <> t["name"], key} end)

    for row <- rows do
      proofs = [row | Map.get(row, "additional", [])]
      keys = Enum.map(proofs, &Map.fetch!(tests, &1["test_id"]))

      detected =
        for %{"killed_by" => by} <- matrix["mutants"], Enum.any?(by, &(&1 in keys)), do: by

      %{
        id: row["id"],
        file: row["file"],
        line: row["line"],
        killed: length(detected),
        unique: Enum.count(detected, &(&1 -- keys == []))
      }
    end
  end

  @doc "Suggest an advisory repair for each unresolved challenge, with no per-case blame."
  @spec repairs([map()], map()) :: [map()]
  def repairs(strength, scenarios) do
    for %{status: :measured, problems: n} = item <- strength, n > 0 do
      {action, message} = advice(item)

      repair = %{
        action: action,
        advisory: true,
        message: message,
        obligation: item.obligation,
        run: item.run,
        survivor: item.survivor
      }

      case item.cases do
        [one] -> Map.put(repair, :scenario, scenarios[one.id])
        _ -> repair
      end
    end
  end

  defp advice(%{survivor: nil} = item),
    do:
      {:inspect_challenge,
       "Inspect the challenge for #{item.obligation}. Check timeouts, invalid changes and reviews."}

  defp advice(item) do
    change = item.survivor

    subject =
      case item.cases do
        [one] -> one.id
        _ -> item.obligation
      end

    message = "#{subject} missed #{change["id"]} at #{change["at"]} (#{change["mutation"]})."

    if item.protected,
      do:
        {:review_proof,
         "#{message} Keep the approved proof. Add a tagged test in test/contracts/strength/ " <>
           "or ask the maintainer to review the protected proof."},
      else: {:strengthen_proof, "#{message} Check the rule and strengthen its assertions."}
  end

  @doc "Show what was tested and how to start or repeat a challenge."
  @spec preview([map()]) :: String.t()
  def preview([]), do: ""

  def preview(items) do
    "\n\nProof strength (advisory)\n" <> Enum.map_join(items, "\n", &line/1)
  end

  defp line(%{status: :measured} = item) do
    counts =
      "#{item.killed} killed, #{item.survived} survived, #{item.timeouts} timed out, #{item.invalid} invalid"

    cases =
      Enum.map_join(
        item.cases,
        "\n",
        &"    #{&1.id} · #{&1.killed} detected · #{&1.unique} unique"
      )

    "  #{item.obligation} · #{item.scope} · #{Enum.join(item.modules, ", ")} · #{counts}\n#{cases}"
  end

  defp line(item) do
    run = if item[:run], do: Enum.join(item.run, " "), else: item.message

    "  #{item.obligation} · #{item.status} · #{run}"
  end
end
