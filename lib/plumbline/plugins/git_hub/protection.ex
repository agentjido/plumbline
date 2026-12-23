defmodule Plumbline.Plugins.GitHub.Protection do
  @moduledoc false
  @doc "Combine active rules and classic protection for the selected branch."
  @spec branch(map()) :: map()
  def branch(ctx) do
    {rules, classic} = protections(ctx)

    review =
      either(
        rule(rules, "pull_request", &field(&1, "require_code_owner_review")),
        classic_owner_review(classic)
      )

    %{
      "branch.force_push_blocked" =>
        either(rule(rules, "non_fast_forward"), blocked(classic, "allow_force_pushes")),
      "branch.deletion_blocked" =>
        either(rule(rules, "deletion"), blocked(classic, "allow_deletions")),
      "branch.pr_required" => either(rule(rules, "pull_request"), reviews_required(classic)),
      "branch.checks_required" =>
        ctx.params |> required_checks(rules, classic) |> Map.values() |> all(),
      "branch.owner_review" => all([review, ownership(ctx.fetch.(:codeowners))])
    }
  end

  defp protections(%{branch: %{"protected" => false}, rules: []}), do: {[], :absent}
  defp protections(ctx), do: {ctx.rules, ctx.protection}

  defp blocked(classic, name) do
    case field(classic, name) do
      %{"enabled" => enabled} when is_boolean(enabled) -> not enabled
      _ when classic == :absent -> false
      _ -> nil
    end
  end

  defp reviews_required(:absent), do: false

  defp reviews_required(classic) when is_map(classic),
    do: is_map(classic["required_pull_request_reviews"])

  defp reviews_required(_), do: nil

  defp classic_owner_review(classic) do
    case reviews_required(classic) do
      true -> field(classic["required_pull_request_reviews"], "require_code_owner_reviews")
      other -> other
    end
  end

  @doc "Identify required contexts that belong to the configured GitHub App."
  @spec required_checks(map(), list() | nil, map() | atom()) :: map()
  def required_checks(params, rules, classic) do
    for name <- params.required_checks, into: %{} do
      modern =
        rule(rules, "required_status_checks", fn p ->
          check(field(p, "required_status_checks"), "integration_id", name, params.app_id)
        end)

      {name <> " required", either(modern, classic_check(classic, name, params.app_id))}
    end
  end

  defp classic_check(:absent, _, _), do: false

  defp classic_check(classic, name, app) when is_map(classic) do
    case classic["required_status_checks"] do
      nil -> false
      settings -> check(field(settings, "checks"), "app_id", name, app)
    end
  end

  defp classic_check(_, _, _), do: nil

  defp check(items, key, name, app) when is_list(items) do
    Enum.any?(items, &match?(%{"context" => ^name, ^key => ^app}, &1))
  end

  defp check(_, _, _, _), do: nil

  defp rule(rules, type, test \\ fn _ -> true end)

  defp rule(rules, type, test) when is_list(rules) do
    for %{"type" => ^type} = rule <- rules, reduce: false do
      result -> either(result, test.(rule["parameters"]))
    end
  end

  defp rule(_, _, _), do: nil

  defp ownership(:absent), do: false

  defp ownership(text) when is_binary(text) do
    entries = text |> String.split("\n") |> Enum.map(&String.split(&1, ~r/\s+/, trim: true))

    all(
      Enum.map(
        ~w(.github/workflows/ci.yml .github/workflows/release.yml),
        &owned?(entries, &1)
      )
    )
  end

  defp ownership(_), do: nil

  defp owned?(entries, path) do
    dir = Path.dirname(path)
    root = Path.dirname(dir)
    suffix = "*" <> Path.extname(path)

    paths = [
      path,
      root <> "/",
      root <> "/**",
      dir <> "/",
      dir <> "/*",
      dir <> "/**",
      dir <> "/" <> suffix
    ]

    patterns = ["*", "**", suffix] ++ paths ++ Enum.map(paths, &("/" <> &1))

    Enum.reduce(entries, false, fn
      [glob | owners], previous ->
        if glob in patterns, do: reviewer?(owners), else: previous

      [], previous ->
        previous
    end)
  end

  defp reviewer?(owners) do
    owners
    |> Enum.take_while(&(not String.starts_with?(&1, "#")))
    |> Enum.any?(&String.contains?(&1, "@"))
  end

  defp field(map, key, transform \\ &Function.identity/1)
  defp field(map, key, transform) when is_map_key(map, key), do: transform.(map[key])
  defp field(_, _, _), do: nil

  defp all(values) do
    cond do
      false in values -> false
      Enum.all?(values, &(&1 == true)) -> true
      true -> nil
    end
  end

  defp either(true, _), do: true
  defp either(_, true), do: true
  defp either(false, false), do: false
  defp either(_, _), do: nil
end
