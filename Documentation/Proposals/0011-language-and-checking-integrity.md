# 0011 · Language and checking integrity

[Delivery plan and scoreboard](0011-delivery.md)

**Implementing · Working draft**

Can a developer tell which machine ran, what the checker explored and why the result was accepted? Train 11 joins two investigations. The [semantic core](0011a-semantic-core.md) carries a model's meaning into Swift and TLA+. The [generated runtime](0011b-generated-runtime.md) explores how much behavior can live in the library.

## A result that needs context

Consider a machine with one path through three complete snapshots.

| Step | Phase | History | History below 2 |
|---|---|---|---|
| Start | A | 0 | Yes |
| Advance | B | 1 | Yes |
| Advance | A | 2 | No |

A search using phase as its VIEW can return to the first representative and miss the violation. The projected graph also contains a cycle, even if the last concrete snapshot is terminal. A report should say which identity the search used. A claim that the cycle repeats needs a concrete closing edge and compatible continuation.

## What a developer sees

For `ViewedHistoryReport.byPhase`, the [report formatter](../../Sources/SwiftTLA/Checker/CheckReport.swift#L603) includes these lines in its description.

```text
Different complete snapshots may share this identity. Checks are scoped to retained representatives.
Invariants and reachability also check applicable constraint boundaries.
…
VIEW name · phaseKey
```

This is a compact rendering of the [external client’s report fields](../../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/NativeReportClientTests.swift). It illustrates the same three-state model with a limit of three and the expectation that the invariant holds. Formatting is illustrative.

```text
historyBelowTwo                         VIEW phaseKey           Full snapshot
Start history                           0                       0
Retained history                        0, 1                    0, 1, 2
Stopped because                         exhausted               counterexample
Observed                                satisfied               violated
Expectation                             satisfied               satisfied
Selection                               metWithinScope          failed
Counterexample                          none                    advance → advance
```

Even with equality comparison, the left column cannot supply exact completion because its identity is projected. The right column supplies a concrete refutation and stopped early. If the developer expects the violation, that expectation succeeds while the observation remains violated.

## What PR 504 changes

In [PR 504](https://github.com/RoyalPineapple/SwiftTLA/pull/504) at [974a1b11](https://github.com/RoyalPineapple/SwiftTLA/commit/974a1b11e8b38cf1bf142bf735104b9ccd4b1218), the [report API](../../Sources/SwiftTLA/Checker/CheckReport.swift) adds public `CheckReport.ExactCompletion`, `ExactExplorationEvidence` and `Coverage.exactExplorationEvidence(requiring:checkDeadlock:)`. Only the report can construct the completion value. Existing callers can keep using `checkReport` and `exactExplorationUnmetReasons`. There is no required model-source migration for these additions.

For a CI assertion that requires full coverage, replace a check of exhaustion alone with the following pattern. Here `scenario` is the full-history scenario, with all starts and no VIEW.

```swift
let scenario = ViewedHistoryReport.Machine.ValidationScenario.run(
    "fullHistory", checking: [.historyBelowTwo], deadlock: nil
)
let report = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
switch report.coverage.exactExplorationEvidence(requiring: [.historyBelowTwo]) {
case .complete(let evidence):
    print(evidence.coverage.selectionSummary)
case .insufficient(let reasons):
    print(reasons)
}
```

A strict client rejects insufficient evidence and checks the selection separately on completion. Pass `checkDeadlock: true` when required. The [coverage fixture](../../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/NativeCoverageClientTests.swift) demonstrates a complete search with a failed expectation. For claims about application replay, use [publicSendEvidence](../../Sources/SwiftTLA/Checker/CounterexampleReplay.swift). The PR also adds `replayFairCycle(for:from:)` for a concrete cycle. Existing graph witnesses remain useful even when public replay is unavailable.

## Choosing the default

[Current policy](../../Sources/SwiftTLA/Checker/MachineValidation.swift) defaults to `.fingerprint64` for generated, full-snapshot searches on 64-bit hosts. VIEW compares projected identities by equality. Caller-provided identities retain equality. The comparison choice and the graph identity are independent.

**Decision rule for ordinary generated checks.** Keep explicit settings stable. Use equality for strict exact requests. Compare exact and fingerprint modes on HourClock, Binary Search, Token Ring, Bakery and Nano Medium, on macOS and Ubuntu. Fix starts, checks, budgets and flags. Alternate at least five measured Release runs per mode after warm-up. Publish the raw times, median and peak resident memory by model and host. Require matching outcomes and labeled graphs on the ordinary fixtures, then separately demonstrate the injected collision and honest reporting of both policies.

Choose exact by default if it completes every case within the existing budgets, with median time and peak memory each at most 1.20 times the fingerprint baseline on Binary Search, Token Ring and Bakery. Use HourClock and Nano Medium as correctness controls only. Nano Medium is checked through a view, and the checker always compares views exactly, so it has no fingerprint run to time. Both of its settings must report exact comparison, the same outcome and the same labeled graph. Keep the current ordinary default if exact misses those costs and correctness controls pass. A behavioral discrepancy or missing measurement blocks a decision. The owner locked the 1.20 ratio on 17 December 2026, before any of these results were collected. The owner agreed to make Nano Medium a correctness control on the same day, also before they were collected. The ratio does not change after measurement. An exact requirement never falls back to fingerprints.

## Work under consideration

| Area | How we would test it |
|---|---|
| 11.1 · Checking evidence | Track legal starts, exclusions, comparison policy, completion, observed verdict and expectation separately through the checker, CLI and XCTest. Force a collision on a three-state path. Require equality for caller-defined identities. Measure exact and 64-bit fingerprint search on matching inputs. |
| 11.2 · Binding and primitives | Shadow a collection operation and exchange two same-typed fields. Reject a mismatch even when both hold the same value. |
| 11.3 · Language boundary | Identify the supported Swift vocabulary. Give an authored diagnostic when a construct has no supported interpretation. Try compile-only Swift checks where the type system can distinguish the error. |
| 11.4 · Atomic turns | Overflow before a later guard fails. Check the first failure, preceding writes and unchanged public state. Refuse a paired action and check both participants and queues. |
| 11.5 · Public execution | Preserve separate branch occurrences when two arms yield the same complete snapshot. Commit that snapshot once. Exercise distinct outcomes and failures separately. |
| 11.6 · Fairness and witnesses | Compare weak and strong fairness on small independent graphs. Replay the closing edge. Include the phase example above and a refinement step hidden by the projection. |
| 11.7 · Independent comparisons | Compare hand-counted starts, labeled edges, failures and selected outcomes with generated Swift and configured TLC. Change HourClock's wrap from 1 to 2 and require the comparison to detect it. |
| 11.8 · Process continuations | Measure separately. A legal initial process position may need a live input before any earlier return. Try the Bakery example in 0011a. |
| 11.9 · Public guarantees | Have a client distinguish an expected violation from a satisfied property and an incomplete search from exhaustion using typed results alone. |
| 11.10 · Build-time checks | Try an opt-in host executable for selected small checks after compilation. Surface missing checks and unmet expectations. Show scope and stopping reason when evidence is insufficient. Exercise strict mode. |
| 11.11 · Incremental reuse | Reuse completed successful checks only when the inputs and evidence still match. Test stale entries, partial writes and concurrent builds. |

## Build experiment

Start with an uncached run. Repeat unchanged, edit an unrelated file, then change a transitive helper and a selected property. Count checker launches per check and measure elapsed time. The key must cover the compiled machine and its dependencies, compiler and checker versions, target and flags, starts, configuration, selected requirements, limits, constraints, VIEW, fairness and comparison policy. Reapply the evidence requirements on a hit. Discard corrupt entries. Keep independent release validation fresh.

## Still open

How small can the cache input manifest be while still detecting relevant changes? Can the existing transition checks distinguish a withdrawal of nine from a requested ten? Try these questions on real clients before adding API. SIL analysis and universal compiler verification are outside this proposal.
