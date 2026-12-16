# Preserve the module name used by existing callers.
# credo:disable-for-next-line CredoNaming.Check.Consistency.ModuleFilename
defmodule Plumbline.Credo.Check.Refactor.MaxFileLength do
  @moduledoc "Report one finding when a source file exceeds the physical line limit."

  use Credo.Check,
    category: :refactor,
    base_priority: :high,
    param_defaults: [max_lines: 1_500],
    explanations: [
      check: "Review large files for responsibilities that can be tested independently.",
      params: [max_lines: "Maximum physical lines, including documentation and blank lines."]
    ]

  @impl true
  def run(%SourceFile{} = file, params) do
    source = SourceFile.source(file)
    limit = Params.get(params, :max_lines, __MODULE__)
    count = line_count(source)

    if count > limit and not Regex.match?(~r/\A# @generated\b/, source) do
      [
        format_issue(IssueMeta.for(file, params),
          line_no: limit + 1,
          message:
            "File has #{count} lines (limit #{limit}, #{count - limit} over). " <>
              "Review module responsibilities before splitting the file."
        )
      ]
    else
      []
    end
  end

  defp line_count(""), do: 0

  defp line_count(source) do
    breaks = length(:binary.matches(source, "\n"))
    if String.ends_with?(source, "\n"), do: breaks, else: breaks + 1
  end
end
