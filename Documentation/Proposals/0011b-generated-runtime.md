# 0011b · Generated runtime

[Delivery plan and scoreboard](0011-delivery.md)

**Implementing · Working draft** · [Parent proposal](0011-language-and-checking-integrity.md)

**Generate the model. Ship the machinery in the library.**

When unrelated models emit the same code, first ask if any caller needs it. Then look for existing library operations. Keep specialized field access, predicates, transition bodies and atomic commits where they matter.

## What a client should notice

An existing client should still import the same modules, construct a configured machine, send an action and replay a witness without changing a line. Smaller expansions should improve the cost of building that client. We have measured repeated source, not a build-time gain.

[PR 504](https://github.com/RoyalPineapple/SwiftTLA/pull/504) carries ordered writes into both outputs, assigns failure arms before emission and shares prefix construction in the formal backend. Its [generated bindings](../../Sources/SwiftTLACompiler/Frontend/NativeActionFailureRecording.swift) already call [library recording operations](../../Sources/SwiftTLA/Runtime/CheckingContext.swift). The four emitter reductions removed 113 handwritten lines in isolation. Across the wider change from `661d6538` to `e3ee10cb`, handwritten production code shrank by 166 lines while eleven regenerated engines grew by 2,259. The migrations below are proposals.

## What prompted this investigation?

At `8002a9d1`, the eleven generated engines contained 47,151 lines. Of those, 7,648 fell within identical five-line windows found in every engine. Renaming model types and field references consistently within each window raised that count to 9,241. This includes punctuation, formatting and model-specific work with similar shapes. It measures repetition. Actual savings require regeneration.

## First change

[The machine emitter](../../Sources/SwiftTLACompiler/Backends/Swift/SwiftEmitter+Machine.swift) emits update support before choosing all action implementations. Move that decision after action selection. If every emitted action has a direct step body, omit the private update type. Keep authored branch locations independent. If even one general visitor needs the type, emit it once. Validate the output of the real generator before counting a deletion.

## First experiments

| Observation at that revision | Proposed change | Control |
|---|---|---|
| Eleven private `_Updates` declarations occupied 620 lines. No other reference appeared in those engines. | Emit the type only when a selected action needs the general update route. | Include enabled-only actions, an actionless machine and a mixed machine. Preserve authored branch locations independently. |
| 213 of 404 recorded writes occurred after the last textual write-failure recorder in their evaluation function. | Omit history only where no reachable continuation can observe it. Remove unused checkpoints. | A final throwing RHS still reports its own failure. A shared prefix may be needed by either sibling. Keep rollback and complete commits. |
| Collection snapshots repeatedly copy, mutate and project a buffer. | Reuse existing sequence replacement and append operations where equivalent. | Preserve lazy conversion, index diagnostics, single evaluation and the value at the time of each write. |
| Throwing bindings repeat error handling. | Benchmark a library helper for ordinary bindings. | Distinguish model failures from callback errors. Check exclusive access and rethrow behavior. |
| 122 initialization closures spell out 665 projection entries. | Skip unreachable projections and avoid expanding every earlier field at every step. | Measure increasing field counts. Keep lazy, immutable branch-local prefixes for a late error, a valid sibling, selected starts and invariant failures. |

## API and ownership decisions

**Visibility.** Macro expansions are compiled in a client module. An underscored public name or hidden documentation still leaves a callable symbol. Try `@_spi(Generated)` for new runtime hooks in a separate client using only normal imports, including any public inlinable code. Reject that design if expansion requires the application to opt into SPI, or if serialization or availability breaks. Prefer an existing public operation or retain the specialized code. Any new ordinary public symbol needs an explicit API review, compatibility policy and API-diff entry. Keep SPI out of application examples.

**Explicit policy.** The compiler selects identity, VIEW, constraints, fairness, initial domain, property expectations and failure rules. Library functions receive those choices explicitly. A shared implementation can adapt context or forward arguments. It cannot infer full-state checking from a missing VIEW handler, substitute a fairness profile or discard a missing selection. Exercise invalid selections and compare protocol and concrete dispatch. In particular the existing generic capture path can reconstruct levels from events while generated capture obtains levels directly.

**Ownership.** [Sequence append](../../Sources/SwiftTLA/Runtime/NativeMachineOperations.swift) creates a local array value and appends to it. Source alone cannot tell us how often the buffer is copied. Compare unique and shared buffers at increasing sizes. Try consuming a dead input and using the existing in-place operation on exclusively owned storage. Preserve the old snapshot when it remains observable. End the exclusive access before invoking a visitor, actor callback or external effect. Test reentry and thrown callbacks against rollback and the original shared value.

**Actors.** The [manifest](../../Package.swift) enables strict concurrency checking. Require a Swift 6 language-mode build of the participating runtime and external client before trying shared actors. Test sendability, actor isolation and unchanged initializer availability. A Swift 6 toolchain alone does not establish language mode.

## Priority order

Start with the unused type and diagnostic deletions above. Then take the following eight experiments in order. The first three address policy duplication with little reason to change the hot loop. The last three depend on the measurements and isolation checks above.

1. **Scenario defaults.** Preserve direct capture, level reporting, failed starts, configured VIEW and fairness through both generic and concrete callers.
2. **Configuration forwarding.** Look for defaults for compilation identity, key paths and parameter projection without widening the public API.
3. **Field metadata.** Derive display names from field identities only when their meanings agree. Include renamed fields with distinct Swift, display and formal spellings.
4. **Checking context.** Share adaptation and restoration on early return, callback failure and nested evaluation. Preserve register updates.
5. **Configuration storage.** Share selection and expectation normalization. An expected violation alone can select a property. Keep interactions and formal outputs aligned.
6. **Replay.** Visit the selected action until the complete snapshot matches. Check hidden control, configuration and failure precedence. Avoid collecting every successor.
7. **Traversal.** Measure the outer candidate loop separately from the inner deterministic visitor. Keep callbacks outside the model-error catch. Preserve yield order, multiplicity, branch publication and early termination.
8. **Actor forwarding.** Try a shared actor only if existing construction, isolation and actionless clients still work.

## How to decide

Compare production, the preceding optimized baseline and the individual change. Alternate repeated Release samples with the same host, toolchain, flags, model, starts, inputs, dispatch and reporting. Compare outcomes first. Record raw times, medians, allocations and generated size for successful execution, exploration, replay, early exit and failures as applicable. Exercise recording on and off.

Build the same external package with 1, 4 and 16 actions and a collection-heavy model. Measure clean Debug and Release wall time, single-model incremental edits and peak compiler memory. Compare specialized symbol counts, linked text size and stripped binary size with identical optimizer and linker flags. Run at least five alternating Release samples per variant. Report medians and ranges. Reject a helper that changes results, breaks ordinary imports or violates the project's existing performance gates. Investigate increased specialization or compilation cost before adopting it.

Remove superseded templates in the same change. Regenerate all eleven engines twice to check that output stabilizes. Include a small external model. Count library additions separately from emitter and generated deletions. Recheck the combined stack against the existing performance limits. Record a reason for keeping specialized code when sharing costs too much or changes behavior.
