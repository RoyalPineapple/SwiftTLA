# 0011b · Generated runtime

**Proposed · Working draft** · [Parent proposal](0011-language-and-checking-integrity.md)

**Generate the model. Ship the machinery in the library.**

When unrelated models emit the same code, first ask if any caller needs it. Then look for existing library operations. Keep specialized field access, predicates, transition bodies and atomic commits where they matter.

## What prompted this investigation?

At `8002a9d1`, the eleven generated engines contained 47,151 lines. Of those, 7,648 fell within identical five-line windows found in every engine. Renaming model types and field references consistently within each window raised that count to 9,241. This includes punctuation, formatting and model-specific work with similar shapes. It measures repetition. Actual savings require regeneration.

## First experiments

| Observation at that revision | Proposed change | Control |
|---|---|---|
| Eleven private `_Updates` declarations occupied 620 lines. No other reference appeared in those engines. | Emit the type only when a selected action needs the general update route. | Include enabled-only actions, an actionless machine and a mixed machine. Preserve authored branch locations independently. |
| 213 of 404 recorded writes occurred after the last textual write-failure recorder in their evaluation function. | Omit history only where no reachable continuation can observe it. Remove unused checkpoints. | A final throwing RHS still reports its own failure. A shared prefix may be needed by either sibling. Keep rollback and complete commits. |
| Collection snapshots repeatedly copy, mutate and project a buffer. | Reuse existing sequence replacement and append operations where equivalent. | Preserve lazy conversion, index diagnostics, single evaluation and the value at the time of each write. |
| Throwing bindings repeat error handling. | Benchmark a library helper for ordinary bindings. | Distinguish model failures from callback errors. Check exclusive access and rethrow behavior. |
| 122 initialization closures spell out 665 projection entries. | Skip unreachable projections and avoid expanding every earlier field at every step. | Measure increasing field counts. Keep lazy, immutable branch-local prefixes for a late error, a valid sibling, selected starts and invariant failures. |

## Where to try sharing

1. **Scenario defaults.** Preserve direct capture, level reporting, failed starts, configured VIEW and fairness through both generic and concrete callers.
2. **Checking context.** Share adaptation and restoration on early return, callback failure and nested evaluation. Preserve register updates.
3. **Actor forwarding.** Try a shared actor only if existing construction, isolation and actionless clients still work.
4. **Replay.** Visit the selected action until the complete snapshot matches. Check hidden control, configuration and failure precedence. Avoid collecting every successor.
5. **Traversal.** Measure the outer candidate loop separately from the inner deterministic visitor. Keep callbacks outside the model-error catch. Preserve yield order, multiplicity, branch publication and early termination.
6. **Configuration storage.** Share selection and expectation normalization. An expected violation alone can select a property. Keep interactions and formal outputs aligned.
7. **Configuration forwarding.** Look for defaults for compilation identity, key paths and parameter projection without widening the public API.
8. **Field metadata.** Derive display names from field identities only when their meanings agree. Include renamed fields with distinct Swift, display and formal spellings.

## How to decide

Compare production, the preceding optimized baseline and the individual change. Alternate repeated Release samples with the same host, toolchain, flags, model, starts, inputs, dispatch and reporting. Compare outcomes first. Record raw times, medians, allocations and generated size for successful execution, exploration, replay, early exit and failures as applicable. Exercise recording on and off.

Remove superseded templates in the same change. Regenerate all eleven engines twice to check that output stabilizes. Include a small external model. Count library additions separately from emitter and generated deletions. Recheck the combined stack against the existing performance limits. Record a reason for keeping specialized code when sharing costs too much or changes behavior.
