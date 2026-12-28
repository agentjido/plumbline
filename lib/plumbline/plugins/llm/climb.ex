defmodule Plumbline.Plugins.LLM.Climb do
  @moduledoc false
  alias Plumbline.Plugins.LLM.{Codex, Inputs, Specs, Verification, Workspace}

  @spec run(keyword(), function() | nil) :: nil
  def run(opts, writer \\ nil) do
    limit = limit!(opts)
    start = System.monotonic_time(:millisecond)
    root = File.cwd!()
    out = output!(opts[:live], root)
    {writer, sandbox} = writer!(opts[:provider], out, writer)
    {standard, spec, files} = Inputs.project!(opts[:spec])
    trusted = spec.policy.local_providers

    if out && not Enum.all?(standard.checks, &Plumbline.Config.local?(&1, trusted)),
      do:
        raise(
          ArgumentError,
          "Live climbs accept only local built-in checks or explicitly trusted local providers"
        )

    ids = Map.keys(spec.scenarios)

    assessment =
      if out,
        do: Verification.full(root, files, ids, sandbox, trusted),
        else: Verification.preview(standard, files, ids, trusted)

    if assessment.standard != Plumbline.Ratchet.snapshot(standard, []) and out != nil,
      do: raise(ArgumentError, "The copy changed the project standard. Check verifier inputs")

    base = Verification.reviewed!(assessment, spec.scenarios)
    inputs = %{spec: spec, source: files}

    state = %{
      base: base,
      spec: spec,
      dir: root,
      out: out,
      writer: writer,
      sandbox: sandbox,
      files: files,
      calls: 0,
      history: [],
      feedback: [],
      limit: limit
    }

    {status, final} =
      if out do
        File.mkdir!(out)
        File.chmod!(out, 0o700)
        Workspace.save(out, "inputs", inputs)
        Workspace.save(out, "baseline", base)
        accepted = Path.join(out, "accepted")
        Workspace.copy(root, accepted, files)
        loop(%{state | dir: accepted})
      else
        {:preview, state}
      end

    ^files = Workspace.source(root, spec.policy.verify)
    if out, do: true = Workspace.manifest(final.dir) == final.files

    publish(status, final, start, opts[:agent])
  end

  defp output!(nil, _), do: nil

  defp output!(path, root) do
    expanded = Path.expand(path)
    parent = File.cd!(Path.dirname(expanded), &File.cwd!/0)
    out = Path.join(parent, Path.basename(expanded))

    if String.trim(path) == "" or File.lstat(out) != {:error, :enoent} or
         String.starts_with?(out, root <> "/"),
       do: raise(ArgumentError, "Use a new directory outside the project")

    out
  end

  defp writer!(provider, nil, nil) when provider in [nil, "codex"], do: {nil, nil}

  defp writer!("codex", out, nil) do
    exe = Codex.executable!()
    {&Codex.run(exe, &1, &2), out}
  end

  defp writer!(nil, out, writer) when is_binary(out) and is_function(writer, 2), do: {writer, nil}
  defp writer!(nil, _, _), do: raise(ArgumentError, "Use --provider codex with --live NEW_DIR")
  defp writer!(_, _, _), do: raise(ArgumentError, "Only --provider codex supports --climb")

  defp limit!(opts) do
    Keyword.validate!(opts, [:climb, :spec, :live, :agent, :limit, :provider])
    limit = opts[:limit] || 1

    unless limit > 0 and (opts[:live] != nil or opts[:limit] == nil),
      do: raise(ArgumentError, "Use a positive --limit with --live")

    limit
  end

  defp publish(status, final, start, agent) do
    out = final.out

    report = %{
      status: status,
      spec: spec_summary(final.spec, final.base),
      workspace: final.dir,
      scope_passed: final.base.scope and final.base.suite,
      passed: final.base.passed == true,
      unassessed: final.base.unassessed,
      project_passed: final.base.passed,
      remaining: final.base.remaining,
      harness_starts: final.calls,
      attempts: final.calls,
      history: Enum.reverse(final.history),
      accepted_tree: final.base.tree,
      elapsed_ms: System.monotonic_time(:millisecond) - start,
      accepted_steps:
        Enum.count(final.history, &(&1.decision in [:accepted, :already_satisfied])),
      next: next_request(final)
    }

    if out, do: Workspace.save(out, "report", Map.drop(report, [:next]))

    if agent,
      do: IO.puts(JSON.encode!(report)),
      else:
        IO.puts(
          "#{status} · scope_passed #{report.scope_passed} · project_passed #{project_verdict(report)} · Harness starts #{final.calls}\n" <>
            Enum.map_join(report.spec.scenarios, "\n", &"#{&1.status} · #{&1.name}") <>
            "\n" <> preview(report)
        )

    if status not in [:complete, :preview], do: exit({:shutdown, 1})
  end

  defp project_verdict(%{project_passed: nil}), do: "unknown (behavior checks only)"
  defp project_verdict(report), do: to_string(report.project_passed)

  defp spec_summary(spec, base) do
    scenarios =
      for {id, item} <- Enum.sort_by(spec.scenarios, fn {_, item} -> item.selection.line end) do
        %{
          name: item.selection.tags["scenario"],
          file: if(id in base.met, do: item.active, else: item.file),
          status: base.checks[id]
        }
      end

    %{name: spec.name, sha256: spec.digest, scenarios: scenarios}
  end

  defp next_request(state) do
    cond do
      not ready?(state.base) ->
        nil

      is_nil(state.out) ->
        request(state)

      true ->
        Map.drop(Specs.prompt(state.spec, state.base, state.feedback), [:prompt, :prompt_sha256])
    end
  end

  defp ready?(%{suite: true, gaps: [id | _], checks: checks}), do: checks[id] == :drift
  defp ready?(_), do: false

  defp request(s) do
    case Specs.prompt(s.spec, s.base, s.feedback) do
      nil ->
        nil

      prompt ->
        contracts = for {_, item} <- s.spec.scenarios, path <- [item.file, item.active], do: path
        request = Codex.prepare(with_rejected_edit(prompt, s), s.dir, s.files, contracts)
        if s.writer && !s.sandbox, do: %{request | provider: "fixture"}, else: request
    end
  end

  # Only send the relative source diff on retry. Never forward command logs.
  defp with_rejected_edit(request, %{feedback: []}), do: request

  defp with_rejected_edit(request, s) do
    diff = File.read!(Path.join(s.out, "edit-#{s.calls}.diff"))
    excerpt = String.slice(diff, 0, 6000)
    %{request | prompt: request.prompt <> "\nRejected edit (excerpt)\n" <> excerpt}
  end

  defp preview(%{next: nil, scope_passed: true}), do: "No selected gap."
  defp preview(%{next: nil}), do: "No writer prompt. Check the test suite and missing evidence."

  defp preview(%{next: %{prompt: _} = request}) do
    Enum.join(
      [request.provider, request.target, request.spec_sha256] ++
        Enum.concat(Enum.map(request.guidance, & &1.path), [request.prompt]),
      "\n"
    )
  end

  defp preview(%{next: request}), do: "Remaining gap " <> request.target

  defp loop(s) do
    cond do
      not s.base.suite ->
        {:blocked, s}

      s.base.scope ->
        {:complete, s}

      not ready?(s.base) ->
        {:blocked, s}

      true ->
        case step(s) do
          {:continue, next} -> loop(next)
          stop -> stop
        end
    end
  end

  defp step(s) do
    id = hd(s.base.gaps)
    item = s.spec.scenarios[id]
    dir = Path.join(s.out, "candidate")
    Workspace.copy(s.dir, dir, s.files)

    try do
      if item.file != item.active,
        do: File.rename!(Path.join(dir, item.file), Path.join(dir, item.active))

      locked = Workspace.manifest(dir)
      true = locked[item.active] == item.sha256
      focus = Verification.focused(dir, locked, item, s.sandbox)

      if match?({:error, _}, focus),
        do: raise(ArgumentError, "Missing or invalid test evidence for #{item.active}")

      entry = %{target: id, from: s.base.tree, proof: item.sha256, before: focus}

      cond do
        focus.exit == 0 -> verify(s, dir, locked, entry, focus, [])
        s.calls >= s.limit -> {:budget_exhausted, s}
        true -> edit(s, dir, locked, entry, request(s))
      end
    after
      File.rm_rf!(dir)
    end
  end

  defp run_writer(writer, dir, prompt) do
    writer.(dir, prompt)
  rescue
    e in Mix.Error -> {:error, Exception.message(e)}
  end

  defp edit(s, dir, locked, entry, request) do
    entry = Map.put(entry, :prompt_sha256, request.prompt_sha256)
    s = %{s | calls: s.calls + 1}
    Workspace.save(s.out, "prompt-#{s.calls}", Map.delete(request, :prompt))

    case run_writer(s.writer, dir, request.prompt) do
      {:ok, process} ->
        files = Workspace.manifest(dir)
        changes = Workspace.changes(locked, files)
        entry = Map.put(entry, :process, process)

        cond do
          changes == [] ->
            stop(s, entry, :invalid_output)

          not Enum.all?(changes, &Inputs.editable?(s.spec.policy, &1)) ->
            stop(s, Map.put(entry, :changes, changes), :protected_edit)

          true ->
            record_edit(s, dir, files, entry, changes)
        end

      {:error, reason} ->
        stop(s, entry, reason)
    end
  end

  defp record_edit(s, dir, files, entry, changes) do
    case System.cmd("diff", ~w(-ruN accepted/lib candidate/lib),
           cd: s.out,
           stderr_to_stdout: true
         ) do
      {diff, 1} ->
        File.write!(Path.join(s.out, "edit-#{s.calls}.diff"), diff, [:exclusive])
        check_edit(s, dir, files, entry, changes)

      _ ->
        stop(s, entry, :diff_failed)
    end
  end

  defp check_edit(s, dir, files, entry, changes) do
    case Verification.focused(dir, files, s.spec.scenarios[entry.target], s.sandbox) do
      %{exit: _} = focus ->
        verify(s, dir, files, entry, focus, changes)

      {:error, %{locations: []}} ->
        stop(s, entry, :missing_evidence)

      {:error, reason} ->
        errors = [%{reason: reason, changed_files: changes}]

        row =
          Map.merge(entry, %{
            decision: :rejected,
            changes: changes,
            tree: Workspace.tree(files),
            errors: errors
          })

        retry_edit(%{s | history: [row | s.history]}, errors)
    end
  end

  defp stop(s, entry, reason),
    do:
      {:stopped,
       %{s | history: [Map.merge(entry, %{decision: :stopped, reason: reason}) | s.history]}}

  defp verify(s, dir, files, entry, focus, changes) do
    head =
      Verification.full(
        dir,
        files,
        Map.keys(s.spec.scenarios),
        s.sandbox,
        s.spec.policy.local_providers
      )
      |> Verification.reviewed!(s.spec.scenarios)

    ^files = Workspace.manifest(dir)
    true = Workspace.manifest(s.dir) == s.files

    errors =
      Verification.focus_errors(entry.before, focus) ++
        Verification.issues(s.base, head, entry.target, focus)

    decision =
      cond do
        errors != [] -> :rejected
        entry.before.exit == 0 -> :already_satisfied
        true -> :accepted
      end

    row =
      Map.merge(entry, %{
        decision: decision,
        changes: changes,
        tree: head.tree,
        errors: errors,
        focus: focus
      })

    Workspace.save(s.out, "step-#{length(s.history) + 1}", head)
    next = %{s | history: [row | s.history]}

    cond do
      errors == [] ->
        File.rename!(s.dir, s.dir <> ".prior")
        File.rename!(dir, s.dir)
        File.rm_rf!(s.dir <> ".prior")
        {:continue, %{next | files: files, base: head, feedback: []}}

      :standard_changed in errors or entry.before.exit == 0 ->
        {:stopped, next}

      true ->
        retry_edit(next, errors)
    end
  end

  defp retry_edit(s, errors) do
    if errors == s.feedback, do: {:stopped, s}, else: {:continue, %{s | feedback: errors}}
  end
end
