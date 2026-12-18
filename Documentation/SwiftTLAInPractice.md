# SwiftTLA in practice

[← SwiftTLA](../README.md) · [Ticket Office](#ticket-office) · [Validation](#how-do-we-know-the-checker-works) · [Camera](#camera) · [Sorted Merge](#sorted-merge) · [Dijkstra](#dijkstra)

Start with an actor that sells the same seat twice. Then see how to check the effects a camera requests, the values a merge can lose and the progress a lock can promise.

<a id="ticket-office"></a>

## Can a Swift actor sell the same seat twice?

There’s one seat left, and Alice and Bob both want it. You’ve put the booking logic inside an actor. It owns the seating plan, checks availability and takes payment. Only one caller can execute its isolated code at a time.

So we’re safe, right?

There’s an `await` in the middle of the purchase.

```mermaid
sequenceDiagram
    participant A as Alice
    participant O as Ticket Office
    participant B as Bob
    A->>O: Can I buy A1?
    Note over O: Seat available. Awaiting payment.
    B->>O: Can I buy A1?
    Note over O: Seat still available.
    O-->>A: Payment approved. A1 is yours.
    O-->>B: Payment approved. A1 is yours.
```

While Alice’s payment is being authorized, the actor is free to handle Bob’s request. As far as the ticket office is concerned, A1 is still available.

What must always be true, no matter who pays first?

```swift
@Invariant var oneSeat: Bool { booked.count <= 1 }
```

At most one person can own the seat. That’s an *invariant*, a rule that must hold at the start and after every step.

In the [Ticket Office model](../Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift), we split the purchase at the `await`. Either buyer can begin a purchase, then have their payment approved or declined. We leave the order up to the checker.

It finds a way to break the rule in four steps.

```text
COUNTEREXAMPLE
oneSeat  VIOLATED · expected to hold
From booked: [], pending: [] [snapshot 0]
.begin(buyer: 1) → booked: [], pending: [1] [snapshot 1]
.begin(buyer: 2) → booked: [], pending: [2, 1] [snapshot 2]
.approve(buyer: 1) → booked: [1], pending: [2] [snapshot 3]
.approve(buyer: 2) → booked: [1, 2], pending: [] [snapshot 4]
```

### Replay a counterexample

Those four actions are Swift values. You can set a breakpoint, step through the failure in Xcode and keep the exact sequence as a regression test.

```swift
let replay = try witness.replay(from: start)
#expect(replay.machine.state.booked == [1, 2])
```

[Replay](../Sources/SwiftTLA/Checker/CounterexampleReplay.swift#L68-L118) calls the machine’s public `send` method and compares the configuration and complete snapshot with the checker’s record after every step.

<details>
<summary>Find and replay the double booking in Swift Testing</summary>

This example belongs in the [Ticket Office test target](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficePolicyTests.swift). A sold seat is a valid stopping point, so we turn off deadlock detection. The search has a budget of 32 states. Running out of budget with states left to explore would give us an incomplete result.

```swift
import SwiftTLA
import Testing
@testable import TicketBooking

@Test func doubleBooking() throws {
    let configuration = TicketOffice.Configuration(reserveFirst: false)
    let start = try TicketOffice.Machine.makeMachine(configuration: configuration)
    let report = try start.checkReport(
        properties: [.oneSeat], checkDeadlock: false, maximumStates: 32
    )
    guard case .counterexample(let witness) = report.outcome else {
        Issue.record("Expected a double booking")
        return
    }
    #expect(witness.violations == [.invariant(.oneSeat)])
    let replay = try witness.replay(from: start)
    #expect(replay.machine.state.booked == [1, 2])
}
```

[Follow the same trace on a fresh actor](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficePolicyTests.swift#L19-L39) and compare the actor’s state before and after each action.

</details>

### Reserve the seat before taking payment

The mistake was treating an unsold seat as an available seat. Alice needs to hold A1 while she pays.

We can make that decision in the same actor step that starts the purchase. With `reserveFirst` enabled, the third guard turns Bob away while Alice’s payment is pending.

```swift
@Action mutating func begin(@In(Self.buyers) buyer: Int) throws {
    try require(booked.isEmpty)
    try require(!pending.contains(buyer))
    try require(!reserveFirst || pending.isEmpty)
    pending.insert(buyer)
}
```

If Alice’s payment fails, Bob gets his chance. If it succeeds, the seat is hers. Now ask the checker the same question again.

| Booking policy | What the checker found |
|---|---|
| Check availability without reserving | Both buyers booked A1 in four steps |
| Reserve before payment | Five reachable states, six transitions, no double booking |

For these two buyers and one seat, [there are no other reachable states left to check](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficePolicyTests.swift#L44-L57). We also [tried the race on the actor](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficeTests.swift#L104-L129), this time letting Bob go first at the payment step.

**[Try both designs in the Ticket Office app →](../Examples/ApplePlatformExamples/README.md#ticket-office)** Choose when Alice and Bob arrive, approve or decline their payments, or select **No reservation** and replay the counterexample one step at a time.

## Design it once. Check it. Run it.

Suppose you’ve checked a model of your booking system. How do you keep the implementation in sync as the design changes?

Write the configuration, state, and transitions on one `@TLAModel` struct. The macro generates `Configuration`, `State`, `Action`, and `Machine`. Each `@Action` method becomes one atomic transition. `@In(Self.buyers)` limits the generated `buyer` argument to the two buyers.

When the checker tries to book A1 for Bob, **it runs the same Swift code** that handles his purchase in the [ticket office actor](../Examples/ApplePlatformExamples/Sources/TicketBooking/TicketPurchaseSession.swift).

<details>
<summary>See the complete Swift model</summary>

```swift
import SwiftTLA
import SwiftTLAMacros

/// Two buyers, one seat. A payment can finish after another buyer has started.
@TLAModel
public struct TicketOffice {
    public let reserveFirst: Bool
    public var pending: Set<Int> = []
    public var booked: Set<Int> = []

    static let buyers = 1...2

    @Action mutating func begin(@In(Self.buyers) buyer: Int) throws {
        try require(booked.isEmpty)
        try require(!pending.contains(buyer))
        try require(!reserveFirst || pending.isEmpty)
        pending.insert(buyer)
    }

    @Action mutating func approve(@In(Self.buyers) buyer: Int) throws {
        try require(pending.contains(buyer))
        pending.remove(buyer)
        booked.insert(buyer)
    }

    @Action mutating func decline(@In(Self.buyers) buyer: Int) throws {
        try require(pending.contains(buyer))
        pending.remove(buyer)
    }

    @Invariant var oneSeat: Bool { booked.count <= 1 }
}
```

</details>

```mermaid
flowchart TD
    Model["Your @TLAModel struct"] --> Swift["Generated Swift machine"]
    Swift --> App["Your application"]
    Swift --> Native["Native model checker"]
    Model --> Formal["TLA+ module and configuration"]
    Formal --> TLC["TLC model checker"]
```

The native checker runs entirely in Swift on macOS and Linux. You can also [export the model to TLA+](GeneratedMachines.md#export-formal-artifacts) and explore it with TLC, the TLA+ model checker.

<a id="how-we-validate-swifttla"></a>

## How do we know the checker works?

When a checker tells you it has explored every reachable state, how do you know it hasn’t missed one?

The TLA+ community has published a [collection of specifications](https://github.com/tlaplus/Examples) for algorithms and protocols. We’ve been translating them into Swift and comparing the behavior of our machines with the originals.

The original matters. A mistake in our compiler could show up in both the generated Swift and the exported TLA+. An independently written specification gives us a way to catch it.

```mermaid
flowchart TD
    S["Swift model"] --> N["Native Swift execution"]
    S --> T["TLC on the generated TLA+"]
    U["Published specification"] --> R["TLC on the original TLA+"]
    N --> C["Compare states, labeled transitions and selected outcomes"]
    T --> C
    R --> C
```

Consider [Dijkstra’s mutual exclusion algorithm](https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/dijkstra-mutex/DijkstraMutex.tla). Four processes competing for a shared resource gave us **33,288,512 reachable states and 146,157,712 labeled transitions**.

Two machines can have exactly the same number of states and still behave quite differently. We compared which actions were possible in each state and where each action led.

All three agreed on the earlier port. Those results are tied to the listed revisions. The `@Process` port requires fresh comparisons. [Four-process comparison](../Ports/Verification/UpstreamExamples/coverage.json#L2763-L2782)

<details>
<summary>Inspect the published results for safety and progress</summary>

| Published comparison | Reachable states | Labeled transitions | Selected properties that held |
|---|---:|---:|---|
| [4 processes · safety](../Ports/Verification/UpstreamExamples/coverage.json#L2763-L2782) | 33,288,512 | 146,157,712 | Mutual exclusion |
| [3 processes · safety and progress](../Ports/Verification/UpstreamExamples/coverage.json#L2741-L2760) | 90,882 | 282,807 | Mutual exclusion and `DeadlockFreedom` |

The four-process run checked safety. The three-process run also checked [progress under weak fairness](#a-lock-that-never-opens). Each record links to the revision and runs for that configuration.

[How graph comparison works](FiniteGraphComparison.md) · [How we check temporal properties](TemporalSymmetryConformance.md)

</details>

<a id="camera"></a>

## The right state. The wrong effect.

Imagine tapping **Discard Recording** and finding the video in your library later. Where would you look if the camera had gone through all the right states?

In our [SwiftUI camera app](../Examples/ApplePlatformExamples/Sources/AVPipelineExample/AVPipelineExampleApp.swift), saving and discarding a recording both start by asking AVFoundation to stop the writer. When the writer finishes, the app has to decide what to do with the file.

SwiftTLA can check what an action asks the outside world to do. The `cancellingDiscardsTheClip` invariant requires that in the discarding phase, the only request is to discard the current clip. The camera declares its typed effect family on the model and makes each request at the action line that issues it. [Camera workflow](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L189-L191)

The test changes `discardClip` to `keepClip` while leaving the phase update to `discarding` in place. [Mutation test](../Tests/SwiftTLATests/Semantics/TransitionEffectDeliveryTests.swift#L77-L81)

```text
Swift: .writerFinished(attempt: 1)
  → currentAttempt: 1, lastFailedAttempt: 0, lastSavedAttempt: 0,
    phase: discarding, previewedItem: 0 [snapshot 8]
  · requested keepClip(attempt: 1)
```

In the recorded comparison, the native checker and TLC both identified the broken invariant, the writer callback and the request to keep clip 1.

<details>
<summary>Follow the writer callback and compare the two counterexamples</summary>

The writer callback first checks that the attempt matches the current recording. It then checks the phase. A cancelling recording moves to `discarding` and requests `discardClip`. An accepted callback in `recording` or `stopping` moves to `saving` and requests `keepClip`. [Writer callback](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L104-L114) · [Late-callback tests](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/CameraAdoptionProofTests.swift#L136-L184)

| Camera model | Native Swift | TLC |
|---|---|---|
| Original | Search exhausted | Check completed |
| One-line change | `cancellingDiscardsTheClip` violated | Same invariant violated |

The test reads the final action and requested effect from TLC's counterexample. These lines come from the earlier protocol-based camera comparison, with CI timestamps removed.

```text
Swift: .writerFinished(attempt: 1) → currentAttempt: 1, lastFailedAttempt: 0, lastSavedAttempt: 0, phase: discarding, previewedItem: 0 [snapshot 8] · requested keepClip(attempt: 1)
TLC: ["location": ["beginLine": 28, "endColumn": 3373, "beginColumn": 770, "endLine": 28, "module": "CameraWorkflow"], "name": "writerFinished", "context": ["attempt": 1], "parameters": ["attempt"]] requested [["keepClip(attempt:)", [[0, 1, "", 0]]]]
```

The [test](../Tests/SwiftTLATests/Semantics/TransitionEffectDeliveryTests.swift#L154-L175) checks the invariant, writer action, request count, name and attempt. [Run 49094861804](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49094861804/job/151019467790) exercised both protocol and enum effect declarations. The protocol form has since been removed: `@Effects` now goes only on an enum, and the camera declares its effects as one.

The [native check](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/CameraAdoptionProofTests.swift#L31-L54) explored every reachable state for two attempt IDs and two media IDs, reached all five goals and satisfied the rule for returning to live preview. The [live camera](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraLiveMachine.swift) runs the same transitions with larger limits. SwiftTLA checks the request. The [AVFoundation driver](../Examples/ApplePlatformExamples/Sources/AVPipelineExample/CameraDriver.swift) and the file system carry out the deletion.

</details>

<details>
<summary>See the generated TLA+ rule for saving and discarding</summary>

While recording, the user should be able to choose either **Stop and Save** or **Discard Recording**. The Swift invariant requires both actions to be enabled in the recording phase. [Camera workflow](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L172-L174)

```tla
recordingOffersSaveAndDiscard ==
    (IF (phase /= "recording")
     THEN TRUE
     ELSE (IF ENABLED stopRecording
           THEN ENABLED cancelRecording
           ELSE FALSE))
```

`ENABLED` asks whether an action is possible. The rule leaves the choice to the user. The [exported configuration](GeneratedMachines.md#export-formal-artifacts) tells TLC which behavior and properties to check.

*The TLA+ excerpt comes from a separate camera export, with whitespace adjusted.*

</details>

<a id="sorted-merge"></a>

## A perfectly sorted, incorrect result

Merge `[1]` and `[2]`. Suppose the result is `[1]`. It’s sorted. It has no duplicates. **It’s missing the 2.**

Sorted Merge takes two sorted lists and emits each distinct value once. Its `pick` turn exits the loop only when both inputs are exhausted. The defective version exits as soon as either input runs out. [Sorted Merge model](../Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift#L32-L57)

```diff
- if leftTaken == left.count && rightTaken == right.count {
+ if leftTaken == left.count || rightTaken == right.count {
```

```mermaid
flowchart TD
    Inputs["Left [1] · Right [2]"] --> First["Pick and append 1"]
    First -->|Original loop| Next["Pick and append 2"]
    Next --> Good["Finished · [1, 2]"]
    First -->|Defective loop| Bad["Finished · [1] · missing 2"]
    style Bad fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
```

The defective result can satisfy the ordering invariant. The test checks a second invariant for missing values after completion. A temporal property asks whether the loop ever finishes. [Tail-dropping test](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L160-L173)

```swift
@Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
```

The bounded test requires an exhausted search and satisfied termination for all 400 pairs of sorted lists of length zero through three over `{0, 1, 2}`, including repeats. [Exhaustive merge test](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L126-L139)

The compiler derives the control location from the `@Process` method. `pick` returns `.pending` to commit a duplicate skip and stay at `pick`. It returns `.completed(true)` to enter the loop body or `.completed(false)` to exit it. [Sorted Merge process](../Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift#L25-L57)

[Step through the algorithm in SwiftUI →](../Examples/ApplePlatformExamples/README.md#merge-two-sorted-lists)

<details>
<summary>Inspect the completion rule, fairness assumption and larger execution tests</summary>

```swift
@Invariant var finishedMergeHoldsEveryInputValue: Bool {
    position != .finished || (left.allSatisfy { value in merged.contains(value) }
        && right.allSatisfy { value in merged.contains(value) })
}

@Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.pick, .finish, .append]) }
```

The invariant checks input coverage when the process finishes. The fairness rule supplies the scheduling assumption for the termination property. If a non-stuttering step from the group remains enabled, some step from that group must eventually occur. [Sorted Merge fairness declaration](../Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift#L65)

The execution tests compare the generated result with `Set(left).union(right).sorted()`, including a run with 5,000 elements on one side and 4,000 on the other. The stepping test checks that calls to `send` reach the same snapshot as `runToCompletion`. [Execution tests](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L22-L63) · [Stepping test](../Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L65-L86) · [Published test run](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49094861804/job/151019467667)

</details>

<a id="dijkstra"></a>

## A lock that never opens

**At most one process may be in the critical section.** A lock that never lets anyone in satisfies that rule.

In Dijkstra’s mutual exclusion model, each process follows the same code. The checker can switch between processes at each modeled step. `position[process]` reads the control location derived from the process’s awaited turns. [Dijkstra model](../Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L144-L166)

```swift
@TLAName("MutualExclusion") @Invariant var mutualExclusion: Bool {
    processes.allSatisfy { first in
        processes.allSatisfy { second in
            first == second || !(position[first] == .critical && position[second] == .critical)
        }
    }
}
```

When a process is trying to enter, `DeadlockFreedom` requires that *some* process eventually reach the critical section. `anyoneCritical` checks whether any process is there.

```swift
@TLAName("DeadlockFreedom") @Temporal func deadlockFreedom(@In(\Self.processes) process: Process) -> TemporalProperty {
    .leadsTo(position[process] != .releaseClaim && position[process] != .withdrawIntent
        && position[process] != .nonCritical, anyoneCritical)
}
```

That word *some* matters. This rule alone allows one process to starve while others take turns.

The [four-process comparison](#how-do-we-know-the-checker-works) covered safety. The [three-process configuration](../Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutexChecks.swift) also checked progress under weak fairness. A process could stay outside the protocol indefinitely. Neither run checked individual starvation freedom.

## Try it in your own project

You tap **Save**, keep typing and see **Saved** just as an earlier save finishes. Is it safe to close the document?

[Work through the example in Swift Testing](GettingStarted.md). Give the checker a small editor and one rule. Find the failing order, replay the actions, fix the handler and keep a regression test.

| If you're interested in… | Start here |
|---|---|
| Trying SwiftUI | [Build a counter and a clock](CounterAndClock.md) |
| Building an app | [Generated machines, SwiftUI, actors and effects](GeneratedMachines.md) |
| Writing a model | [Actions, choices and control flow](ModelAuthoring.md#independent-atomic-steps) |
| Diagnosing a failure | [Read a counterexample and replay public actions](GeneratedMachines.md#understand-a-failure) |
| Connected devices | [Browse a Bluetooth peripheral](../Examples/ApplePlatformExamples/README.md#browse-a-peripheral) · [Recover from a hub reset](../Examples/ApplePlatformExamples/README.md#accessory-reset) |
| Algorithms | [Watch four sorts run](../Examples/ApplePlatformExamples/README.md#watch-four-sorts-run) · [Step through Sorted Merge](../Examples/ApplePlatformExamples/README.md#merge-two-sorted-lists) |
| Distributed systems | [Two-phase commit](../Ports/Sources/UpstreamPorts/transaction_commit/TwoPhaseCommit.swift) · [Snapshot isolation](../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift) |
| Comparing Swift and TLC | [Initial states and labelled transitions](FiniteGraphComparison.md) · [Temporal properties and symmetry](TemporalSymmetryConformance.md) |
