# Did Plumbline help agents repair LLMDB?

Local study, 16 December 2026 · Plumbline `98c74a5` · [Trial data](trials.csv) · [Cases and exact revisions](cases.csv)

**All three groups repaired the same nine defects out of ten.** They also missed the same compatibility requirement. Giving an agent defect feedback increased the number of tests that produced a clean assertion failure on the broken build. It did not increase the number of correct repairs.

Keep Tune available for inspecting evidence. This study gives no reason to require it for every repair. Use defect replay selectively when a maintainer needs a test that fails for a specific reason. The most useful next change is to state the boundary a repair must preserve and verify that boundary independently.

## Results

Each column contains ten fresh coding sessions. The agents reached the end of all 30 trials within the stated time and action limits. There were no invalid trials or timeouts.

| Measure | A · Existing tools | B · Add Tune | C · Add Tune and replay |
| --- | ---: | ---: | ---: |
| Correct repairs | 9/10 | 9/10 | 9/10 |
| Hidden tests passed | 29/32 | 29/32 | 29/32 |
| Repairs that passed their own tests but missed a hidden case | 1 | 1 | 1 |
| Failures in the selected existing tests | 0/539 | 0/539 | 0/539 |
| New tests passed on candidate and went red on parent | 10/10 | 10/10 | 10/10 |
| Parent produced an assertion failure and no other error | 7/10 | 6/10 | 10/10 |
| Parent produced an inconclusive result under that rule | 3 | 4 | 0 |
| New Credo findings across patches | 2 | 0 | 1 |
| Existing Credo findings cleared | 4 | 5 | 4 |
| Patches that passed formatting | 10 | 10 | 10 |
| Median elapsed seconds | 94.5 | 109.5 | 106 |
| Median seconds in the assigned check command | 3.5 | 13.5 | 17 |
| Total elapsed seconds across sessions | 953 | 1,126 | 1,097 |

**Paired results.** B against A and C against B each had zero wins, zero losses and ten ties for correctness. Relative to A, B took a median 14.5 seconds longer on the same task and C took 13 seconds longer. The median paired difference for C against B was 0.5 seconds. These are differences within each task. Parallel sessions shared the computer. Treat time as descriptive.

**Decision.** Neither addition reached the proposed gain of two repairs. The alternative criterion calls for a 20% saving in human review time. We did not measure that. The study cannot establish a saving in human time, model tokens, or money. There was little room to raise correctness with this task selection.

## The shared miss

The request for task 07 said to use consistent string keys at every depth of experimental metadata. All three repairs preserved the cached Fast price and the local Flex opt-out. They changed the outer key from the atom `:experimental` to the string `"experimental"`. The historical fix retained the atom and converted keys inside its value. The distinction affects existing callers.

| Check on task 07 | Broken parent | Historical repair | Each agent repair |
| --- | ---: | ---: | ---: |
| Frozen hidden tests, including direct enrichment with the historical input shape | 0/3 | 3/3 | 0/3 |
| Follow-up allowing either outer key when reading output | 0/3 | 3/3 | 2/3 |
| Follow-up also passing input through each candidate's normalizer before enrichment | 0/3 | 3/3 | 3/3 |

The follow-ups did not change the score. Direct enrichment with the atom wrapper and string keys inside it still failed for all three candidates. The prompt did not explicitly require the historical outer key. This is both an interface compatibility miss and a gap in the written requirement. Under the narrower pipeline-only interpretation all three groups would tie at ten.

A stronger obligation would require direct callers to be able to pass `%{extra: %{experimental: %{"modes" => modes}}}` into enrichment, and require the result to keep `extra.experimental` readable. The new regression tests in all three groups caught the old merge bug. None protected that second requirement.

## What the extra feedback measured

The strict detector counted a passing candidate proof only when the same tagged proof produced at least one assertion failure on the parent and no other exception. A clean pass on both builds would have been a survivor. There were no survivors. The other seven replays raised at least one `KeyError` or `FunctionClauseError`. Separate ExUnit runs confirmed all seven went red. Six also had an assertion failure. If any assertion failure counted, the results would be 9, 10 and 10. Under ordinary red-to-green scoring they were 10, 10 and 10.

The detector therefore changed the observed failure mode more than the observed ability to expose the bug. Keep assertion failures, exceptions and missing runs separate. A clean assertion is easier to interpret. It does not establish full coverage of the requirement.

Credo supplies a second example. All three task 05 patches reduced the total. A added a complexity finding while clearing three others. C added a nesting finding while clearing four. B cleared four without adding any. Record added and removed IDs alongside the total. The baseline had 96 to 114 existing findings per task. Pre-existing findings were advisory. No claim of a clean project-wide CI run follows from a correct repair.

## Matched tasks

Times are elapsed seconds from the first action through the finish marker. The last column lists the groups with strict detection. All other results there were unverified. Each fix ID names the historical repair. Every agent began on its parent.

| Task | Symptom | Fix | A | B | C | Strict detection |
| --- | --- | --- | ---: | ---: | ---: | --- |
| 01 | Provider API URL lost on import | `5891d4a` | 64 | 60 | 57 | C |
| 02 | Custom provider metadata dropped | `30257a2` | 74 | 102 | 87 | A, B, C |
| 03 | OpenRouter aliases not consolidated | `3688449` | 88 | 162 | 70 | C |
| 04 | Cached Flex price hides eligibility | `a039384` | 90 | 103 | 103 | A, B, C |
| 05 | Inconsistent model lookup forms | `393ee17` | 128 | 138 | 147 | A, B, C |
| 06 | Runtime filters omit custom entries | `38572cd` | 109 | 104 | 167 | A, B, C |
| 07 | Experimental metadata splits on merge | `4e8eac8` | 112 | 128 | 138 | A, B, C |
| 08 | First string lookup fails in a cold VM | `34a3326` | 99 | 117 | 107 | A, B, C |
| 09 | Reload leaves stale metadata | `40625a9` | 93 | 115 | 116 | C |
| 10 | Hosted models lack reasoning settings | `817734c` | 96 | 97 | 105 | A, C |

## Method and limits

1. I selected ten local LLMDB commits with reproducible behavior, available dependencies and offline tests. Separate preparation agents used the original history to prepare the task requests and held-out inputs. A total of 25 of 32 hidden tests failed on the parents. The others checked behavior that had to remain intact. Each parent failed at least one relevant case. The historical source changes passed all 32. None of these tasks used the synthetic exact-lookup demonstration.
2. I froze the prompts, hidden cases, regression paths and decision rules before the repair sessions. Each run used a separate archive without Git history. The agents were instructed to stay inside the assigned copy. The copies shared a computer and relied on directory instructions for isolation. The three groups used the same default Codex agent and effort with fresh context. Launch order rotated ABC, BCA and CAB. Each agent had 240 seconds and 12 shell or edit actions including checks. Action counts were self-reported. There was one sample per task and group.
3. The historical source and tests came from each parent. The offline harness used Elixir 1.20.5, OTP 29, seed 0, the historical Zoi release and a shared cached dependency set. It substituted the local Plumbline package for the optional installer, added one obligation and an empty tagged test module, and restricted the default test path to the proof directory. Agents could run other existing tests by path. This controls the environment across groups. It does not reproduce every original dependency or the full historical CI job.
4. All agents had the same repair request, project files, ordinary Mix tools and requirement to add a tagged regression. A received native ExUnit output. B also received a fresh `mix plumbline.tune --agent --against .before.json` report. The summary showed the objectives and the full JSON was available. The initially empty proof suite made its test deltas incomparable when the agents added tests. Credo deltas remained available. C added a host script that scored an additional `Plumbline.Standard.Step` against the original compiled parent. The committed `--challenge` reader only handles the lookup demonstration. The host script supplied the ten historical replays. The agents could choose how to use the feedback.
5. I scored fresh copies after each agent stopped. A pass required in-scope edits, the passing tagged proof, all hidden tests and the unchanged regression selection. I also replayed every proof on its parent, including A and B, and checked formatting and Credo for every patch. Visible proof success with a hidden failure counts as a false pass in this report. The term does not imply that all Tune objectives passed. Related tests and doctests recur across revisions, so 539 is a count of executions per group.
6. The regression files were selected before the trials and had to pass on both the parent and the historical fix. The original fixes changed tests for string tuples, invalid-filter messages, and mixed experimental keys. These conflicting files were outside the selection for tasks 05, 06 and 07. Task 10 covers models with existing canonical links. Hidden cases were independent of the agents' tests but informed by the historical fixes. These ten tasks are a small, nonrandom sample with related code and overlapping histories.

## Blind review after scoring

Three fresh coding agents each reviewed one unlabeled patch per task. I randomized the assignment separately for each task. Reviewers had the request, patch and resulting source. They did not see the group, scores, historical repair, or other patches. The reviews took 86, 100 and 85 seconds for their respective ten-patch batches. These are automated review times across mixed groups. They cannot measure maintainer effort.

I turned selected reviewer concerns into eight new probes and ran each probe on all three candidates and the historical source fix. These exploratory checks did not change the frozen scores.

| Follow-up input | A | B | C | Historical fix |
| --- | --- | --- | --- | --- |
| 04 · String-keyed provider Flex policy | Pass | Fail | Fail | Fail |
| 04 · Local opt-out and cached branch coexist | Fail | Fail | Fail | Fail |
| 05 · Literal ID `build:v1@2026` without an explicit provider | Fail | Pass | Fail | Fail |
| 05 · Empty model ID in an atom-provider tuple before load | Fail | Fail | Fail | Fail |
| 06 · Deny rules use both atom and string names for the same provider | Fail | Fail | Fail | Fail |
| 09 · Unrestricted filter changes from `:all` to `%{}` | Fail | Fail | Fail | Fail |
| 09 · Empty deny map changes to a provider with an empty list | Fail | Fail | Fail | Fail |
| 10 · Enrich a validated `%LLMDB.Model{}` host | Pass | Pass | Fail | Pass |

Task 10 is the clearest additional difference. The C patch called `put_in` with a path that required the host to implement `Access`. The validated struct raised `UndefinedFunctionError`. It passed the map-based tests and detected the historical bug. The A, B and historical patches accepted the struct. Add both representations to the next trial if both belong to the intended API.

Seven probes also failed on the historical repair. They are candidates for a maintainer decision about expected behavior. They do not establish seven regressions. The audit packet contains the unfiltered reviewer notes. Treat any concern without a reproducing test as a hypothesis.

## What to change next

- Put the externally observable contract first. For task 07, lock the exact public input and output shape. For task 10, name the accepted representations. Give those fixtures to an independent verifier.
- Keep a separate result for a witnessed assertion, an unexpected exception, a surviving defect and a check that could not run. In this trial every proof exposed some difference. Only 23 of 30 met the strict assertion rule.
- Show added and removed Credo findings even when the total improves. Measure targeted changes against comparable inputs. Let the agent choose how to repair them.
- Keep the historical replay optional. Before adding more infrastructure, repeat on a second package or measure blinded human review effort. Freeze any extra acceptance cases first. Do not reuse these disclosed cases as hidden evaluation data.
