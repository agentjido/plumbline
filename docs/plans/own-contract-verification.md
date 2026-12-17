# Contract verification in Plumbline 0.7.0

**Purpose** — Keep the contract tests and defect checks usable with one development dependency.

**Status** — Implemented and [verified against LLMDB](../lessons/llmdb-mutation-parity.md).
Each consumer reviews its own lock before migration.

**Reviewed** — 2026-12-17

## Maintainer workflow

1. Declare an obligation in a Plumbline standard or an existing obligations page.
   Tag an ordinary ExUnit test with the obligation ID. Keep scenario names for
   requirements that specify named cases.
2. Run `mix plumbline.ci` to verify the declarations and passing tests.
3. Run `mix plumbline.challenge` on demand. Inspect which tests detect each
   defect. Add a test or explain a survivor. Read the next steps with
   `mix plumbline.climb`. Mutation work must never run in ordinary CI.

Keep decision records, regeneration tools and document templates out of the
engine. Keep formal verification optional. Do not add project-specific checks
to the engine.

## Order and acceptance criteria

1. Pin [Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543).
   Check the source against Hex. Keep its MIT notice and regression cases.
2. Capture a complete reference run in LLMDB with its dependency intact.
   Use the same source, declarations, tests, seed, timeout and toolchain for
   both engines. Compare every mutation site, replacement, verdict, test,
   obligation and survivor. Check the original before and after each run.
   A matching score alone cannot establish parity.
3. Use one declaration and proof inventory for checks and challenges.
   Isolate changed code from the caller. Reject incomplete runs and stale
   evidence. Test macros, protocol implementations and invalid changes.
4. Run the [project checks](../../AGENTS.md) and verify the built Hex archive
   in consumer copies. After exact parity, remove Covenant in the copies.
   Replace `use Covenant.Case` with `use ExUnit.Case`. Check all bindings again.
   Keep the existing quality floors and review each lock change.
5. Ship the package before switching the production Hex constraints. Verify
   Plumbline, Tune, LLMDB and ReqLLM 1.x in that order for adoption. Keep
   unpublished path dependencies out of consumer lock files.

See the [quality ladder](../quality-ladder.md) for the evidence rules.
