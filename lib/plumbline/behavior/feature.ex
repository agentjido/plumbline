defmodule Plumbline.Behavior.Feature do
  @moduledoc """
  Read the English Given/When/Then subset of a behavior feature as data.
  Each tagged feature declares or covers one obligation. A tagged scenario is one
  complete ExUnit proof. Step text is never evaluated.
  """

  alias Plumbline.Standard.Requirement

  @doc "Read one feature or return a diagnostic for its first invalid line."
  @spec read(Path.t(), String.t()) :: {:ok, Requirement.t()} | {:error, String.t()}
  def read(path, prefix \\ "@obligation:") do
    with {:ok, text} <- File.read(path),
         true <- String.valid?(text),
         {:ok, id, lines} <- tag(lines(text), prefix),
         {:ok, title, lines} <- heading(lines, "Feature:"),
         {:ok, cases} <- scenarios(lines, %{}) do
      {:ok, %Requirement{id: id, boundary: path, must: title, cases: cases}}
    else
      false -> {:error, "#{path} needs UTF-8 text"}
      {:error, reason} when is_atom(reason) -> {:error, "Cannot read #{path} (#{reason})"}
      {:error, line, message} -> {:error, "#{path}:#{line} #{message}"}
    end
  end

  defp lines(text) do
    lines = String.split(text, ~r/\R/u)

    entries =
      for {raw, number} <- Enum.with_index(lines, 1),
          line = String.trim(raw),
          line != "",
          not String.starts_with?(line, "#"),
          do: {number, line}

    entries ++ [{length(lines), :end}]
  end

  @doc "Check an ID shared by feature tags and product boundaries."
  @spec valid_id?(term()) :: boolean()
  def valid_id?(id),
    do:
      is_binary(id) and String.valid?(id) and
        Regex.match?(~r/\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z/, id)

  defp tag([{n, line} | rest], prefix) do
    with true <- is_binary(line) and String.starts_with?(line, prefix),
         id = String.replace_prefix(line, prefix, ""),
         true <- valid_id?(id) do
      {:ok, id, rest}
    else
      _ -> {:error, n, "Expected #{prefix}ID"}
    end
  end

  defp heading([{n, line} | rest], prefix) do
    with [^prefix, text] <- split(line),
         true <- text != "" do
      {:ok, text, rest}
    else
      _ -> {:error, n, "Expected #{prefix} followed by text"}
    end
  end

  defp split(:end), do: []
  defp split(line), do: String.split(line, ~r/\s+/u, parts: 2)

  defp scenarios([{_, :end}], cases) when map_size(cases) > 0, do: {:ok, cases}

  defp scenarios([{n, _} | _] = lines, cases) do
    with {:ok, id, lines} <- tag(lines, "@scenario:"),
         false <- Map.has_key?(cases, id),
         {:ok, name, lines} <- heading(lines, "Scenario:"),
         {:ok, given, lines} <- step(lines, "Given"),
         {:ok, action, lines} <- step(lines, "When"),
         {:ok, result, lines} <- step(lines, "Then") do
      scenario = Enum.join(["Scenario: " <> name, given, action, result], "\n")
      scenarios(lines, Map.put(cases, id, scenario))
    else
      true -> {:error, n, "Duplicate scenario ID"}
      error -> error
    end
  end

  defp step(lines, keyword) do
    with {:ok, text, lines} <- heading(lines, keyword) do
      {more, rest} = Enum.split_while(lines, &continuation?/1)
      {:ok, Enum.join([keyword <> " " <> text | Enum.map(more, &elem(&1, 1))], "\n"), rest}
    end
  end

  defp continuation?({_, line}) do
    match?([word, _] when word in ["And", "But"], split(line))
  end
end
