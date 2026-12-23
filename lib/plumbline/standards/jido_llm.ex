defmodule Plumbline.Standards.JidoLLM do
  @moduledoc false

  @questions [
    {"jido_usability",
     "Can a new user complete the first useful task from the public guides? Identify missing steps or ambiguous choices.",
     "Reproduce the first task in an offline test using only the documented steps. Assert the result."},
    {"jido_discoverability",
     "Can a new developer find the right API for a common task? Trace the route from the README to a public function.",
     "Ask a new reader to find the entry point from the README. Check each link and the public signature."},
    {"jido_docs",
     "Do the public examples and descriptions agree with the implementation? Identify a specific discrepancy or missing constraint.",
     "Compare the documented inputs, outputs and errors with the public contract and its implementation. Test the disputed case."},
    {"jido_accuracy",
     "Does each example produce the stated value or error? Identify a concrete input and predict the actual result from the source.",
     "Turn the example into an offline regression test. Assert the exact documented value or error."},
    {"jido_consistency",
     "Do comparable operations use consistent names, arguments and return values? Cite both operations and account for different purposes.",
     "Compare both public specs and call sites. Ask a maintainer whether the same input should have the same contract."},
    {"jido_simplicity",
     "Which indirection or duplicate step can be removed without changing observable behavior? Describe a smaller alternative.",
     "Trace a real call through each layer. Have a maintainer check which invariant each layer protects before simplifying."},
    {"jido_unused",
     "Which definitions look unused in this sample? Treat each as a lead. Explain how to check public API, dynamic dispatch and external callers before considering removal.",
     "Check the public API, dynamic dispatch and external callers before considering removal."},
    {"jido_architecture",
     "Where do responsibilities overlap or cross an intended boundary? Identify the caller, callee and affected behavior.",
     "Trace the dependency in the source and graph. Ask the owners which module should enforce the invariant."},
    {"jido_error_handling",
     "Can a caller identify and recover from a failure? Trace a failing input to the public error and a safe next step.",
     "Test the failing input and assert the public error. Retry with a corrected input and check the result."},
    {"jido_test_quality",
     "Which important behavior could regress while the selected tests still pass? Give a counterexample and identify the missing assertion.",
     "Add a focused assertion. Show that it fails on the proposed defect and passes on the correct implementation."},
    {"jido_maintainability",
     "Can a maintainer extend one public operation safely? Trace a concrete change and identify hidden coupling or missing safeguards.",
     "Walk one extension through the contract, implementation and tests. Have a maintainer check each required edit."}
  ]

  @doc "Collect related questions together while retaining one goal per question."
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
