# Trusted local fixtures only. The Mix task never accepts a writer path.
path = System.fetch_env!("FIXTURE_CLI") |> Path.expand(__DIR__)
true = Path.dirname(path) == __DIR__

writer = fn dir, prompt ->
  spec = %{
    executable: path,
    argv: [],
    cwd: dir,
    env_mode: :replace,
    env: %{"PATH" => "/usr/bin:/bin"},
    runtime_timeout_ms: if(Path.basename(path) == "timeout", do: 250, else: 15_000)
  }

  case Plumbline.Plugins.LLM.Trials.run(spec, prompt, :offline) do
    {output, 0} ->
      if String.valid?(output) and String.trim(output) != "",
        do: {:ok, %{exit: 0, output_sha256: Plumbline.Plugins.LLM.Specs.sha(output)}},
        else: {:error, :invalid_output}

    {_, code} ->
      {:error, inspect({:exit, code})}
  end
end

[out | args] = System.argv()
{opts, [], []} = OptionParser.parse(args, strict: [limit: :integer])
Plumbline.Plugins.LLM.Climb.run([spec: "number", agent: true, live: out] ++ opts, writer)
