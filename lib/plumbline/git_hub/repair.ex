defmodule Plumbline.GitHub.Repair do
  @moduledoc """
  Prepare and verify explicitly selected GitHub changes with host-supplied functions.
  The reader returns decoded values. The writer receives a method, path and body
  in a tuple. There is no default transport or implicit authorization.
  """
  alias Plumbline.Assessment
  alias Plumbline.GitHub.Operation

  @type reader :: (String.t() -> map() | boolean() | nil)
  @type plan :: %{subject: {String.t(), pos_integer()}, ids: [String.t()], operations: [map()]}

  @doc "Read fresh values and group compatible corrections for review. Never write."
  @spec plan!(Assessment.t(), map(), [String.t()], reader()) :: plan()
  def plan!(assessment, %{repository: slug} = profile, ids, get) do
    selected = select!(assessment, ids)
    {base, repo} = repository!(slug, get)

    operations =
      for {kind, keys} <- Operation.groups(),
          chosen = Enum.filter(keys, &MapSet.member?(selected, &1)),
          chosen != [],
          values = Operation.read(get, base, repo, kind),
          change <- List.wrap(change(kind, chosen, values, profile)),
          do: change

    %{subject: {slug, repo["id"]}, ids: ids, operations: operations}
  end

  defp select!(assessment, [_ | _] = ids) do
    rows = Map.new(assessment.results, &{&1.id, &1})

    selected =
      MapSet.new(ids, fn id ->
        with %{action: :plan, status: :drift, fact: key, target: %{equals: value}} <- rows[id],
             true <- id == assessment.standard <> "." <> key,
             true <- Operation.allowed?(key, value) do
          key
        else
          _ -> raise ArgumentError, "check unavailable for repair"
        end
      end)

    if MapSet.size(selected) != length(ids), do: raise(ArgumentError, "duplicate selection")
    selected
  end

  defp select!(_, _), do: raise(ArgumentError, "select specific checks")

  defp repository!(slug, get) do
    unless Regex.match?(~r"\A[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*\z", slug),
      do: raise(ArgumentError, "expected owner/repository")

    base = "repos/" <> slug

    case get.(base) do
      %{
        "id" => id,
        "full_name" => ^slug,
        "visibility" => "public",
        "archived" => false,
        "disabled" => false,
        "permissions" => %{"admin" => true}
      } = repo
      when is_integer(id) and id > 0 ->
        {base, repo}

      _ ->
        raise ArgumentError, "expected an active public repository with admin authority"
    end
  end

  defp change(kind, keys, values, profile) do
    targets =
      for key <- keys,
          target <- [Operation.target!(key, Map.get(values, key, :unknown), profile)],
          target !== values[key],
          into: %{},
          do: {key, target}

    if map_size(targets) > 0 do
      %{kind: kind, before: Map.take(values, Map.keys(targets)), after: targets}
    end
  end

  @doc """
  Rebuild the approved plan from the host's exact allow list and fresh reads.
  Check the repository and prerequisites before each write. Return the completed
  operations in order, including on a conflict or failed verification.
  """
  @spec run(Assessment.t(), map(), plan(), keyword()) ::
          {:ok, [map()]} | {:error, atom(), [map()]}
  def run(assessment, profile, approved, opts) do
    opts = Keyword.validate!(opts, [:get, :write, :allow, :verify_reads])
    reads = Keyword.get(opts, :verify_reads, 1)
    unless reads in 1..5, do: raise(ArgumentError, "expected one to five verification reads")

    with %{ids: ids} when ids != [] <- approved,
         true <- ids === opts[:allow],
         true <- is_function(opts[:get], 1) and is_function(opts[:write], 1) do
      execute(assessment, profile, approved, opts, reads)
    else
      _ -> {:error, :denied, []}
    end
  end

  defp execute(assessment, profile, approved, opts, reads) do
    fresh = plan!(assessment, profile, approved.ids, opts[:get])

    if approved === fresh do
      apply_all(fresh.operations, fresh.subject, opts, reads, [])
    else
      {:error, :conflict, []}
    end
  rescue
    ArgumentError -> {:error, :unavailable, []}
  end

  defp apply_all([], _, _, _, done), do: {:ok, Enum.reverse(done)}

  defp apply_all([change | rest], subject, opts, reads, done) do
    case apply_one(change, subject, opts, reads) do
      :verified -> apply_all(rest, subject, opts, reads, [change | done])
      :ack_lost -> {:error, :ack_lost, Enum.reverse([change | done])}
      reason -> {:error, reason, Enum.reverse(done)}
    end
  end

  defp apply_one(change, {slug, _} = subject, opts, reads) do
    current = fn -> current(subject, change, opts[:get]) end

    if current.() === change.before do
      request = Operation.request("repos/" <> slug, change.kind, change.after)

      case opts[:write].(request) do
        :ok -> verify(current, change.after, reads)
        _ -> verify_failure(current, change.after)
      end
    else
      :conflict
    end
  rescue
    ArgumentError -> :unavailable
  end

  defp current({slug, id}, change, get) do
    {base, repo} = repository!(slug, get)

    if repo["id"] == id do
      Operation.read(get, base, repo, change.kind) |> Map.take(Map.keys(change.before))
    end
  end

  defp verify_failure(current, target) do
    if verify(current, target, 1) == :verified, do: :ack_lost, else: :failed
  end

  defp verify(current, target, reads) do
    cond do
      current.() === target -> :verified
      reads > 1 -> verify(current, target, reads - 1)
      true -> :unverified
    end
  rescue
    ArgumentError -> :unverified
  end
end
