defmodule Plumbline.Contract.Spec do
  @moduledoc """
  A validated Mix command. Use `:capture` to pass its output to the decoder.
  Use `:json` for commands with a `--format json` output option.
  A result file request names an environment variable for a unique path and
  specifies whether the child must write it. The runner reads and removes it.

  The project inputs are always included. Declare additional literal paths,
  glob patterns or environment names in `inputs`. Use `:unknown` when an input
  cannot be tracked. Such checks run normally but saved results cannot be reused.
  """

  @derive {Inspect, except: [:env]}
  @enforce_keys [:args, :description]
  defstruct @enforce_keys ++
              [
                env: [],
                output: :stream,
                inputs: :project,
                settings: %{},
                result_file: nil
              ]

  @type input :: {:path | :glob | :env, String.t()}
  @type t :: %__MODULE__{
          args: nonempty_list(String.t()),
          description: String.t(),
          env: [{String.t(), String.t() | nil}],
          output: :stream | :capture | :json,
          inputs: :project | :unknown | [input()],
          settings: map(),
          result_file: {String.t(), :required | :optional} | nil
        }

  @doc "Convert an existing command to a streaming check."
  @spec command(Plumbline.Plugin.command()) :: t()
  def command({args, description}), do: %__MODULE__{args: args, description: description}

  @doc "Select structured output for assessment without changing the approved check arguments."
  @spec execution_args(t()) :: [String.t()]
  def execution_args(%{output: :json, args: args}) do
    {before, rest} = Enum.split_while(args, &(&1 != "--format"))
    before ++ Enum.drop(rest, 2) ++ ["--format", "json"]
  end

  def execution_args(%{args: args}), do: args

  @doc "Reject invalid process options before starting any check."
  @spec validate!(t(), module()) :: t()
  def validate!(%__MODULE__{} = spec, provider) do
    unless valid_args?(spec.args) and string?(spec.description) and
             String.trim(spec.description) != "" and
             spec.output in [:capture, :stream, :json] and is_map(spec.settings) and
             valid_env?(spec.env) and valid_file?(spec.result_file, spec.env) and
             valid_inputs?(spec.inputs) do
      Mix.raise("Invalid check specification from #{inspect(provider)}.")
    end

    spec
  end

  defp valid_args?([task | _] = args) do
    Enum.all?(args, &string?/1) and String.trim(task) != "" and
      not recursive?(args)
  end

  defp valid_args?(_), do: false

  defp recursive?([task | _]) when task in ["plumbline", "plumbline.ci"], do: true
  defp recursive?(["cmd", "mix" | args]), do: recursive?(args)
  defp recursive?(["--app", _ | args]), do: recursive?(args)

  defp recursive?(["do" | args]) do
    args
    |> Enum.flat_map(fn arg ->
      if String.ends_with?(arg, ","), do: [String.trim_trailing(arg, ","), "+"], else: [arg]
    end)
    |> Enum.chunk_by(&(&1 == "+"))
    |> Enum.any?(&recursive?/1)
  end

  defp recursive?(_), do: false

  defp valid_env?(values) do
    is_list(values) and
      Enum.all?(values, fn
        {key, value} -> env_key?(key) and (is_nil(value) or string?(value))
        _ -> false
      end) and Enum.uniq_by(values, &elem(&1, 0)) == values
  end

  defp valid_file?(nil, _), do: true

  defp valid_file?({key, mode}, env) when mode in [:required, :optional],
    do: env_key?(key) and key != "MIX_ENV" and not List.keymember?(env, key, 0)

  defp valid_file?(_, _), do: false

  defp valid_inputs?(inputs) when inputs in [:project, :unknown], do: true

  defp valid_inputs?(inputs) do
    is_list(inputs) and
      Enum.all?(inputs, fn
        {:env, key} -> env_key?(key)
        {kind, path} when kind in [:path, :glob] -> string?(path) and path != ""
        _ -> false
      end)
  end

  defp env_key?(key), do: string?(key) and key != "" and not String.contains?(key, "=")

  defp string?(text),
    do: is_binary(text) and String.valid?(text) and not String.contains?(text, <<0>>)
end
