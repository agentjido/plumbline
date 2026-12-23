# Adapted from Covenant.Mutate.Recompile (82daa23). See LICENSES/Covenant-MIT.txt.
defmodule Plumbline.Plugins.Mutation.Dependencies do
  @moduledoc false
  @key {__MODULE__, :collector}

  # Runtime traces see ordinary functions executed by macros, including
  # transitive private calls. Compiler events retain direct macro, struct,
  # and module-body references to other callers. Both are needed.
  @doc "Measure compiler and runtime references for one caller in a private VM."
  @spec measure((-> term()), [module()]) :: {term(), [module()] | :all}
  def measure(fun, modules) do
    if __MODULE__ in modules do
      {fun.(), :all}
    else
      measured(fun, modules)
    end
  end

  defp measured(fun, modules) do
    collector = spawn_link(fn -> collect(%{}, false, 0) end)
    session = :trace.session_create(__MODULE__, collector, [])
    previous = Code.get_compiler_option(:tracers)
    :persistent_term.put(@key, collector)
    Code.put_compiler_option(:tracers, [__MODULE__ | previous])

    for module <- Enum.uniq(modules),
        do: :trace.function(session, {module, :_, :_}, true, [:local])

    for {module, name, arity} <- [{:erlang, :function_exported, 3}, {:code, :is_loaded, 1}] do
      head = [:"$1" | List.duplicate(:_, arity - 1)]
      :trace.function(session, {module, name, arity}, [{head, [], [{:message, :"$1"}]}], [:local])
    end

    for {name, arity} <- [
          compile_quoted: 2,
          compile_string: 2,
          compile_file: 2,
          eval_quoted: 3,
          eval_string: 3,
          require_file: 2
        ] do
      :trace.function(session, {Code, name, arity}, true, [:local])
    end

    :trace.function(session, {Module, :create, 3}, true, [:local])
    :trace.process(session, :all, true, [:call, :arity])
    :trace.process(session, collector, false, [:call])

    try do
      owner = self()
      {pid, ref} = spawn_monitor(fn -> send(owner, {self(), :compiled, fun.()}) end)

      result =
        receive do
          {:DOWN, ^ref, :process, ^pid, :normal} ->
            receive do
              {^pid, :compiled, result} -> result
            end

          {:DOWN, ^ref, :process, ^pid, reason} ->
            {:error, "compiler exited: #{inspect(reason)}"}
        end

      :trace.process(session, :all, false, [:call])
      barrier = :trace.delivered(session, :all)

      receive do
        {:trace_delivered, :all, ^barrier} -> :ok
      end

      send(collector, {:result, self(), barrier})

      dependencies =
        receive do
          {^barrier, dependencies} -> dependencies
        end

      {result, dependencies}
    after
      Code.put_compiler_option(:tracers, previous)
      :persistent_term.erase(@key)
      :trace.session_destroy(session)
      send(collector, :stop)
    end
  end

  @doc false
  @spec trace(term(), Macro.Env.t()) :: :ok
  def trace(event, env) do
    module =
      case event do
        {kind, _, module, _, _} when kind in [:remote_macro, :imported_macro] ->
          module

        {kind, _, module, _, _}
        when kind in [:remote_function, :imported_function] and is_nil(env.function) ->
          module

        {:struct_expansion, _, module, _} ->
          module

        _ ->
          nil
      end

    collector = :persistent_term.get(@key, nil)

    if module && collector do
      ref = make_ref()
      send(collector, {:dependency, module, self(), ref})

      receive do
        ^ref -> :ok
      end
    end

    :ok
  end

  defp collect(modules, uncertain, compiles) do
    receive do
      {:dependency, module, caller, ref} ->
        send(caller, ref)
        collect(Map.put(modules, module, true), uncertain, compiles)

      {:trace, _, :call, {Code, :compile_quoted, 2}} ->
        collect(modules, uncertain or compiles > 0, compiles + 1)

      {:trace, _, :call, {module, _, _}} when module in [Code, Module] ->
        collect(modules, true, compiles)

      {:trace, _, :call, {_, _, _}, module} when is_atom(module) ->
        collect(
          Map.put(modules, module, true),
          uncertain or :code.is_loaded(module) == false,
          compiles
        )

      {:trace, _, :call, {module, _, _}} ->
        collect(Map.put(modules, module, true), uncertain, compiles)

      {:result, caller, ref} ->
        send(caller, {ref, if(uncertain, do: :all, else: Map.keys(modules))})
        collect(modules, uncertain, compiles)

      :stop ->
        :ok

      _ ->
        collect(modules, uncertain, compiles)
    end
  end
end
