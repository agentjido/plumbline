defmodule Plumbline.Standards.JidoLLM do
  @moduledoc false

  @questions [
    {"jido_usability",
     "Can a new user reach the documented result by following the first task? Identify a missing step that changes the outcome.",
     "Reproduce the first task in an offline test using only the documented steps. Assert the result."},
    {"jido_discoverability",
     "Can a new developer find the public function that implements a documented task? Trace the route from the README.",
     "Ask a new reader to find the entry point from the README. Check each link and the public signature."},
    {"jido_docs",
     "Does the code honor the documented inputs, outputs and errors? Identify a specific discrepancy or missing constraint.",
     "Compare the documented inputs, outputs and errors with the public contract and its implementation. Test the disputed case."},
    {"jido_accuracy",
     "Does each example produce the stated value or error? Identify a concrete input and predict the actual result from the source.",
     "Turn the example into an offline regression test. Assert the exact documented value or error."},
    {"jido_consistency",
     "Do operations with the same documented purpose accept and return consistent values? Cite both contracts and account for intended differences.",
     "Compare both public specs and call sites. Ask a maintainer whether the same input should have the same contract."},
    {"jido_simplicity",
     "Which steps implement the same rule twice? Show how one simpler path would preserve the specified outcomes.",
     "Trace a real call through each layer. Have a maintainer check which invariant each layer protects before simplifying."},
    {"jido_unused",
     "Which definitions appear unused in this sample? Identify the behavior each may support. Explain how to check public API, dynamic dispatch and external callers before considering removal.",
     "Check the public API, dynamic dispatch and external callers before considering removal."},
    {"jido_architecture",
     "Where does code cross a documented boundary? Identify the caller, callee, rule and affected behavior.",
     "Trace the dependency in the source and graph. Ask the owners which module should enforce the invariant."},
    {"jido_error_handling",
     "Does a failing input produce the documented error? Trace the result to the caller and check the stated recovery step.",
     "Test the failing input and assert the public error. Retry with a corrected input and check the result."},
    {"jido_test_quality",
     "Which written rule could the code violate while the selected tests still pass? Trace each scenario to its assertions. Give a counterexample and identify the missing assertion.",
     "Add a focused assertion. Show that it fails on the proposed defect and passes on the correct implementation."},
    {"jido_maintainability",
     "Which documented behavior could break when a maintainer changes one public operation? Trace the dependency and identify the missing safeguard.",
     "Walk one extension through the contract, implementation and tests. Have a maintainer check each required edit."}
  ]

  @doc "Collect related questions together while retaining one result per question."
  @spec groups() :: [{String.t(), [String.t()]}]
  def groups do
    [
      {"jido_consumer", ~w(jido_usability jido_discoverability jido_docs jido_accuracy)},
      {"jido_design",
       ~w(jido_consistency jido_simplicity jido_architecture jido_maintainability)},
      {"jido_correctness", ~w(jido_unused jido_error_handling jido_test_quality)}
    ]
  end

  @doc "Return the collection that can supply a missing answer."
  @spec group(String.t()) :: String.t()
  def group(name),
    do: Enum.find_value(groups(), name, fn {group, names} -> if name in names, do: group end)

  @doc "Return the built-in review questions in declaration order."
  @spec questions() :: [{String.t(), String.t()}]
  def questions, do: for({name, text, _} <- @questions, do: {name, text})

  @doc "Select a verification step independently of the reviewer's answer."
  @spec verification(String.t()) :: String.t()
  def verification(name) do
    case List.keyfind(@questions, name, 0) do
      {_, _, step} -> step
      nil -> "Check the cited claim and rationale independently against the source."
    end
  end

  @doc "Select the advisory questions. Use the llm plugin to select individual names."
  @spec checks(keyword()) :: list()
  def checks(opts) do
    Keyword.validate!(opts, [])
    [llm: [targets: Enum.map(questions(), &elem(&1, 0))]]
  end
end
