# LLMDB mutation parity

**Purpose** — Verify a migration from Covenant to the [native challenge](../../guides/contracts.md#challenge-a-proof).

**Status** — Verified on the snapshot below. The survivors still need review.

**Reviewed** — 2026-12-17

## What matched

Use [LLMDB b6151ee](https://github.com/agentjido/llmdb/tree/b6151ee95d6a7069dbb85b1257973b9931dcec90)
with the packaged catalog, Elixir 1.20.5 and OTP 29.
[Covenant 0.2.0](https://github.com/tools4imps/covenant/tree/82daa2369fe16b8fddfa7cb721839599cacd0543)
and the Plumbline 0.7.0 candidate gave the same results on all four contract
components. The first comparison kept Covenant and the original tests. Only
after that match did we remove Covenant in a separate copy and replace the
four `use Covenant.Case` lines with ordinary `use ExUnit.Case` lines.
All 17 passing proofs for 11 obligations and all four contract bindings
matched again.

| Component | Changes | Killed | Survived | Invalid |
| --- | ---: | ---: | ---: | ---: |
| `llmdb.lookup` | 76 | 18 | 56 | 2 |
| `llmdb.revision` | 76 | 9 | 65 | 2 |
| `llmdb.selection` | 76 | 2 | 72 | 2 |
| `llmdb.tariff` | 363 | 140 | 210 | 13 |
| **Total** | **591** | **169** | **403** | **19** |

Each row counts a change against one component's tests. Several components
exercise the same source. No test timed out and no result was partial.
Both commands returned status 1 for the unreviewed survivors. Do not treat
migration parity as approval of test quality. For example, a change to
`LLMDB.providers/0` can survive a test for model lookup. Check the promised
behavior before you add tests or explain a survivor.

## Repeat the comparison

1. Start from a clean copy of the snapshot. Keep the catalog, source,
   declarations, test files and toolchain fixed. Run `mix covenant.check`.
   Save `test/contracts/coverage.json` and the output of
   `mix plumbline.tune --agent --only obligation_tests`.
2. For each component above, set `group` to its name. Run the reference
   command. Save its JSON and exit status outside the test project.

   ```sh
   MIX_ENV=test mix covenant.mutate "$group" --seed 0 --timeout 3000 \
     --jobs 1 --out "$reference/$group.json"
   ```

3. In a second copy, update only Plumbline and its dependencies. Keep
   Covenant installed. Repeat the proof checks and run the following command.

   ```sh
   mix plumbline.challenge llmdb.lookup llmdb.revision llmdb.selection llmdb.tariff \
     --seed 0 --timeout 3000
   ```

4. Require `verified_original: true` in each new report under
   `cover/plumbline/challenges/`. Reject focused, failed or incomplete runs.
   Check the coverage bindings and passing proof identities, then compare
   every report as shown below. Stop at the first unexpected difference.
5. In a third copy, remove Covenant and its settings. Change only the
   test setup lines. Keep the async options and all assertions. Repeat the
   Plumbline checks. Review any resulting lock changes separately.

## Compare full results

Set `report` to each original and candidate JSON path. The command below
uses jq 1.7.1. It compares mutation sites, replacements, outcomes, test
and obligation credit, survivor classifications and every unresolved ID.
It omits version metadata, elapsed time, Plumbline integrity fields and
diagnostic wording. Keep array order. Verify the output is nonempty before
you compare its SHA-256 digest.

```sh
jq -ecS '{component, modules, files, seed, timeout_ms, jobs, fail_fast,
 baseline_tests: .baseline.tests, summary, mutants, tests, obligations, survivors,
 unresolved: [.problems[] | capture("mutant (?<id>m[0-9]+) \\(").id] | sort}
 | select((.unresolved|length) == .summary.unsorted)' "$report" | shasum -a 256
```

| Component | Reference SHA-256 |
| --- | --- |
| `llmdb.lookup` | `fc79b2f8babef3a21df5ad72e1de9f75b2fb721e2b1eab4b369e1fa76286040c` |
| `llmdb.revision` | `f0d1b17b01aed731723ce47b6ebe182c8a8fd11f981da755bf69f4ce371c178a` |
| `llmdb.selection` | `03b902ce654e1b0e3dcebd83e656a64b572f77a603658d94797edf970b258912` |
| `llmdb.tariff` | `ca808eb9eea80b984a8545944f37ff9afdc5bed41c537c0cac3653140d815748` |

This comparison covers the four LLMDB contracts at this revision.
See the [migration plan](../plans/own-contract-verification.md) for the
scope and the [engine tests](../../test/plumbline/mutation/) for separate
macro, protocol and survivor checks.

## Use a survivor to improve a test

Keep the reference results intact. Try a change in a separate copy after
you verify parity. In the tariff run, `m292` changed `<` to `<=` in
[`comparison_status/2`](https://github.com/agentjido/llmdb/blob/b6151ee95d6a7069dbb85b1257973b9931dcec90/lib/llm_db/pricing.ex#L473).
The [existing test](https://github.com/agentjido/llmdb/blob/b6151ee95d6a7069dbb85b1257973b9931dcec90/test/contracts/proofs/tariff_contract_test.exs)
used `lte: 100` and `gt: 100`. It never reached the strict lower comparison.

In a local trial, one additional test checked the selected band at 100
and 101 tokens with three equivalent pairs of conditions.

| Short band | Long band |
| --- | --- |
| `%{"lte" => 100}` | `%{"gt" => 100}` |
| `%{lt: 101}` | `%{gte: 101}` |
| `%{"lt" => 101}` | `%{"gte" => 101}` |

At 101 tokens, `<= 101` would select both bands. The new test requires
the long band alone. With the same 363 changes, detections rose from
140 to 161. All previous detections remained. The 13 invalid changes
stayed invalid. This trial did not change the approved LLMDB proof.
