defmodule Plumbline.Plugins.LLM.Findings do
  @moduledoc false
  alias Plumbline.Evidence
  alias Plumbline.Plugins.LLM.{Score, Trials}

  @doc "Keep prior reports open until someone records a decision."
  @spec merge(map(), [map()]) :: [map()]
  def merge(target, answers) do
    old = Map.get(read!(), target.name, [])
    items = for answer <- answers, item <- answer["findings"], do: item
    grouped = Enum.group_by(items, &location/1)
    locations = items |> Enum.map(&location/1) |> Enum.uniq()
    counts = Enum.frequencies_by(locations, &elem(&1, 0))

    current =
      for {anchor, _} = key <- locations do
        entries = grouped[key]
        prior = previous(old, key, hd(entries), counts[anchor])
        id = if prior, do: prior["id"], else: new_id(target.name, key, old)
        merge_one(id, entries, prior, target.question)
      end

    reported = MapSet.new(current, & &1["id"])

    omitted =
      for item <- old,
          not MapSet.member?(reported, item["id"]),
          do: Map.put(item, "reported", false)

    current ++ omitted
  end

  defp location(item) do
    claim = item["claim"] |> String.downcase() |> String.split() |> Enum.join(" ")
    {{item["file"], claim}, item["line"]}
  end

  # Follow a moved citation only when there is a single matching claim and quote.
  defp previous(old, {anchor, _} = key, first, count) do
    matches = Enum.filter(old, &(elem(location(&1), 0) == anchor))

    case matches do
      [one] when count == 1 -> if one["quote"] == first["quote"] or location(one) == key, do: one
      _ -> Enum.find(matches, &(location(&1) == key))
    end
  end

  # A citation can move and leave its former line available to a second finding.
  defp new_id(name, {{file, claim}, line} = key, old) do
    id = [name, file, line, claim] |> JSON.encode!() |> Trials.hash() |> binary_part(0, 16)
    if Enum.any?(old, &(&1["id"] == id)), do: new_id(name <> id, key, old), else: id
  end

  defp merge_one(id, [first | _] = items, old, question) do
    support = Enum.uniq(Enum.map(items, &Map.take(&1, ~w(rationale verify))))

    fresh =
      first
      |> Map.take(~w(file line quote claim rationale verify))
      |> Map.merge(%{
        "id" => id,
        "question" => Trials.hash(question),
        "reported" => true,
        "status" => "unverified",
        "verified" => false,
        "support" => support
      })

    if old && old["quote"] == fresh["quote"] && old["question"] == fresh["question"] do
      combined = Enum.uniq(old["support"] ++ support)

      known = MapSet.new(old["support"], & &1["rationale"])
      retained = Enum.all?(support, &MapSet.member?(known, &1["rationale"]))

      result =
        if retained,
          do: Map.merge(fresh, Map.take(old, ~w(status verified reason confirmation))),
          else: fresh

      Map.put(result, "support", combined)
    else
      fresh
    end
  end

  @doc "Count only open findings against the advisory goal."
  @spec open?(map()) :: boolean()
  def open?(item), do: item["status"] in ~w(unverified confirmed)

  @doc "Persist a reviewed question without replacing decisions on other questions."
  @spec save(String.t(), [map()]) :: :ok
  def save(name, items) do
    Score.save(Evidence.findings(), Map.put(read!(), name, items))
  end

  @doc """
  Record a decision after source edits made the review stale. Confirming still
  needs a current review. A fix may resolve an unverified finding only when its
  cited line no longer matches the quote; the reason then confirms and resolves it.
  """
  @spec resolve_after_fix(String.t(), keyword()) :: map()
  def resolve_after_fix(name, opts) do
    items = Map.get(read!(), name, [])

    cond do
      opts[:dismiss] ->
        decide(name, items, opts)

      opts[:resolve] ->
        fixed = for item <- items, do: fixed(item, opts)
        decide(name, fixed, opts)

      true ->
        Mix.raise(
          "Missing, stale or invalid review for #{name}. Replay a current review to confirm. " <>
            "--dismiss and --resolve of a changed citation work without one."
        )
    end
  end

  defp fixed(%{"status" => "unverified", "id" => id} = item, opts) do
    if id == opts[:resolve] and changed?(item),
      do: Map.merge(item, %{"status" => "confirmed", "confirmation" => opts[:reason]}),
      else: item
  end

  defp fixed(item, _), do: item

  defp changed?(%{"file" => file, "line" => line, "quote" => quote})
       when is_binary(file) and is_integer(line) and line > 0 do
    case File.read(file) do
      {:ok, text} -> String.trim(Enum.at(String.split(text, ~r/\R/), line - 1) || "") != quote
      {:error, _} -> true
    end
  end

  defp changed?(_), do: false

  @doc "Record independent evidence for each decision."
  @spec decide(String.t(), [map()], keyword()) :: map()
  def decide(name, items, opts) do
    reason = String.trim(opts[:reason] || "")

    {action, id} =
      case Keyword.delete(opts, :reason) do
        [{action, id}] when action in [:confirm, :resolve, :dismiss] -> {action, id}
        _ -> Mix.raise("Choose one of --confirm ID, --resolve ID or --dismiss ID.")
      end

    item = Enum.find(items, &(&1["id"] == id)) || Mix.raise("Unknown finding #{id} for #{name}.")
    status = transition!(item["status"], action)

    if reason == "",
      do: Mix.raise("--#{action} requires --reason TEXT with independent evidence.")

    updated =
      Map.merge(item, %{
        "status" => status,
        "verified" => status in ~w(confirmed resolved),
        "confirmation" => if(action == :confirm, do: reason, else: item["confirmation"]),
        "reason" => reason
      })

    save(name, Enum.map(items, fn row -> if row == item, do: updated, else: row end))
    %{message: "#{id} #{status}", finding: updated}
  end

  defp transition!("unverified", :confirm), do: "confirmed"
  defp transition!("confirmed", :resolve), do: "resolved"
  defp transition!(state, :dismiss) when state in ~w(confirmed unverified), do: "dismissed"
  defp transition!(state, action), do: Mix.raise("Cannot #{action} a #{state} finding.")

  defp valid?(items) do
    is_list(items) and
      Enum.all?(items, fn
        %{"id" => id, "status" => status, "support" => support, "claim" => claim} ->
          is_binary(id) and Regex.match?(~r/\A[A-F0-9]{16}\z/, id) and is_binary(claim) and
            is_list(support) and
            Enum.all?(support, &is_map/1) and
            status in ~w(unverified confirmed resolved dismissed)

        _ ->
          false
      end)
  end

  defp read! do
    case File.read(Evidence.findings()) do
      {:ok, json} ->
        data = JSON.decode!(json)

        unless is_map(data) and Enum.all?(Map.values(data), &valid?/1),
          do: raise(ArgumentError, "Invalid findings.json")

        data

      {:error, :enoent} ->
        %{}

      {:error, reason} ->
        raise File.Error, reason: reason, action: "read", path: Evidence.findings()
    end
  end
end
