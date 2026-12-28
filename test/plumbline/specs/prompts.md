# Keep the implementation faithful to the written spec

The maintainer defines the expected behavior. The standard defines the
checks for acceptance. A scenario gives an example. An assertion must
distinguish the specified outcome from a plausible wrong outcome.

Ask a reviewer to trace each rule through the scenarios, assertions and
code. Request a counterexample for each gap and a way to check it. A
reviewer can report an unclear rule or missing evidence. A model answer
alone cannot establish that a requirement passes.

Ask a writer to implement one rule in the last accepted source. Supply
the reviewed test, previous passes and any rejection evidence. Protect
the spec, scenarios, tests and standard. Plumbline runs the checks. If
the rule conflicts with the test, the writer can stop without an edit.

For a missing measurement, request evidence. For measured drift, identify
the rule and how to verify a repair. Act on goals only when requested.
For a consumer trial, the task is the spec and the acceptance tests stay
outside the prompt.
