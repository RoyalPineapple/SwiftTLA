# SwiftTLA in practice

[← SwiftTLA](../README.md) · [Ticket Office](#ticket-office) · [Camera](#camera) · [Sorted Merge](#sorted-merge) · [Dijkstra](#dijkstra)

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

In the [Ticket Office model](../Demo/ApplePlatformDemo/Sources/TicketBooking/TicketOffice.swift), we split the purchase at the `await`. Either buyer can begin a purchase, then have their payment approved or declined. We leave the order up to the checker.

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

### Keep the failure as a test

Those four actions are Swift values. The check that finds them belongs in the [Ticket Office test target](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/TicketOfficePolicyTests.swift). The violation is expected here, so the test marks the issue `#check` records as known and asserts on the report.

```swift
import SwiftTLATesting
import Testing
@testable import TicketBooking

@Test func withoutReservationsTheSeatIsSoldTwice() async throws {
    var report: CheckReport?
    try await withKnownIssue {
        report = try await #check(TicketOffice.self, configuration: .init(reserveFirst: false))
    }
    #expect(report?.outcome == .violated("oneSeat"))
}
```

Send the four actions to a machine to keep the exact sequence as a regression test. You can set a breakpoint and step through it in Xcode.

```swift
var office = try TicketOffice.Machine.makeMachine(configuration: .init(reserveFirst: false))
try office.send(.begin(buyer: 1))
try office.send(.begin(buyer: 2))
try office.send(.approve(buyer: 1))
try office.send(.approve(buyer: 2))
#expect(office.state.booked == [1, 2])
```

### Reserve the seat before taking payment

The mistake was treating an unsold seat as an available seat. Alice needs to hold A1 while she pays.

We can make that decision in the same actor step that starts the purchase. With `reserveFirst` enabled, the third guard turns Bob away while Alice’s payment is pending.

```swift
@Action mutating func begin(@In(Self.buyers) buyer: Int) throws {
    try #when(booked.isEmpty, "The seat is already booked")
    try #when(!pending.contains(buyer), "This buyer is already waiting for approval")
    try #when(!reserveFirst || pending.isEmpty, "Another buyer holds the reservation")
    pending.insert(buyer)
}
```

If Alice’s payment fails, Bob gets his chance. If it succeeds, the seat is hers. Now ask the checker the same question again.

| Booking policy | What the checker found |
|---|---|
| Check availability without reserving | Both buyers booked A1 in four steps |
| Reserve before payment | Five reachable states, six transitions, no double booking |

For these two buyers and one seat, [there are no other reachable states left to check](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/TicketOfficePolicyTests.swift#L44-L57). We also [tried the race on the actor](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/TicketOfficeTests.swift#L104-L129), this time letting Bob go first at the payment step.

**[Try both designs in the Ticket Office app →](../Demo/ApplePlatformDemo/README.md#ticket-office)** Choose when Alice and Bob arrive, approve or decline their payments, or select **No reservation** and replay the counterexample one step at a time.

## Design it once. Check it. Run it.

Suppose you’ve checked a model of your booking system. How do you keep the implementation in sync as the design changes?

Write the configuration, state, and transitions on one `@TLAModel` struct. The macro generates `Configuration`, `State`, `Action`, and `Machine`. Each `@Action` method becomes one atomic transition. `@In(Self.buyers)` limits the generated `buyer` argument to the two buyers.

When the checker tries to book A1 for Bob, **it runs the same Swift code** that handles his purchase in the [ticket office actor](../Demo/ApplePlatformDemo/Sources/TicketBooking/TicketPurchaseSession.swift).

<details>
<summary>See the complete Swift model</summary>

```swift
import SwiftTLA
import SwiftTLAMacros

/// Two buyers, one seat. A payment can finish after another buyer has started.
@TLAModel
public struct TicketOffice {
    public let reserveFirst: Bool
    private(set) public var pending: Set<Int> = []
    private(set) public var booked: Set<Int> = []

    static let buyers = 1...2

    @Action mutating func begin(@In(Self.buyers) buyer: Int) throws {
        try #when(booked.isEmpty, "The seat is already booked")
        try #when(!pending.contains(buyer), "This buyer is already waiting for approval")
        try #when(!reserveFirst || pending.isEmpty, "Another buyer holds the reservation")
        pending.insert(buyer)
    }

    @Action mutating func approve(@In(Self.buyers) buyer: Int) throws {
        try #when(pending.contains(buyer), "This buyer is not waiting for approval")
        pending.remove(buyer)
        booked.insert(buyer)
    }

    @Action mutating func decline(@In(Self.buyers) buyer: Int) throws {
        try #when(pending.contains(buyer), "This buyer is not waiting for approval")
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
    Swift --> Check["#check in your tests"]
```

The checker runs entirely in Swift on macOS and Linux.

<a id="camera"></a>

## The right state. The wrong effect.

Imagine tapping **Discard Recording** and finding the video in your library later. Where would you look if the camera had gone through all the right states?

In our [SwiftUI camera app](../Demo/ApplePlatformDemo/Sources/AVPipelineDemo/AVPipelineDemoApp.swift), saving and discarding a recording both start by asking AVFoundation to stop the writer. When the writer finishes, the app has to decide what to do with the file.

SwiftTLA can check what an action asks the outside world to do. The `cancellingDiscardsTheClip` invariant requires that in the discarding phase, the only request is to discard the current clip. The camera declares its outputs as an `@Outputs` enum and makes each request at the action line that issues it. [Camera workflow](../Demo/ApplePlatformDemo/Sources/AVPipeline/CameraWorkflow.swift#L178-L180)

The test changes `discardClip` to `keepClip` while leaving the phase update to `discarding` in place. [Mutation test](../Tests/SwiftTLATests/Semantics/TransitionEffectDeliveryTests.swift#L75-L79)

```text
Swift: .writerFinished(attempt: 1)
  → currentAttempt: 1, lastFailedAttempt: 0, lastSavedAttempt: 0,
    phase: discarding, previewedItem: 0 [snapshot 8]
  · requested keepClip(attempt: 1)
```

The checker reports the broken invariant, the writer callback and the request to keep clip 1.

<details>
<summary>Follow the writer callback</summary>

The writer callback first checks that the attempt matches the current recording. It then checks the phase. A cancelling recording moves to `discarding` and requests `discardClip`. An accepted callback in `recording` or `stopping` moves to `saving` and requests `keepClip`. [Writer callback](../Demo/ApplePlatformDemo/Sources/AVPipeline/CameraWorkflow.swift#L93-L103) · [Late-callback tests](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/CameraAdoptionProofTests.swift#L124-L184)

The [live camera](../Demo/ApplePlatformDemo/Sources/AVPipeline/CameraLiveMachine.swift) runs the same transitions with larger limits. SwiftTLA checks the request. The [AVFoundation driver](../Demo/ApplePlatformDemo/Sources/AVPipelineDemo/CameraDriver.swift) and the file system carry out the deletion.

</details>

<a id="sorted-merge"></a>

## A perfectly sorted, incorrect result

Merge `[1]` and `[2]`. Suppose the result is `[1]`. It’s sorted. It has no duplicates. **It’s missing the 2.**

Sorted Merge takes two sorted lists and emits each distinct value once. Its `pick` turn exits the loop only when both inputs are exhausted. The defective version exits as soon as either input runs out. [Sorted Merge model](../Demo/ApplePlatformDemo/Sources/MergeAlgorithm/SortedMerge.swift#L32-L57)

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

The defective result can satisfy the ordering invariant. The test checks a second invariant for missing values after completion. A temporal property asks whether the loop ever finishes. [Tail-dropping test](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/SortedMergeCorrectnessTests.swift#L114-L125)

```swift
@Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
```

The bounded test requires an exhausted search and satisfied termination for all 400 pairs of sorted lists of length zero through three over `{0, 1, 2}`, including repeats. [Exhaustive merge test](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/SortedMergeCorrectnessTests.swift#L126-L139)

The compiler derives the control location from the `@Process` method, and `position == .finished` reads it. [Sorted Merge process](../Demo/ApplePlatformDemo/Sources/MergeAlgorithm/SortedMerge.swift#L25-L57)

[Step through the algorithm in SwiftUI →](../Demo/ApplePlatformDemo/README.md#merge-two-sorted-lists)

<details>
<summary>Inspect the completion rule, fairness assumption and larger execution tests</summary>

```swift
@Invariant var finishedMergeHoldsEveryInputValue: Bool {
    position != .finished || (left.allSatisfy { value in merged.contains(value) }
        && right.allSatisfy { value in merged.contains(value) })
}

@Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.pick, .finish, .append]) }
```

The invariant checks input coverage when the process finishes. The fairness rule supplies the scheduling assumption for the termination property. If a non-stuttering step from the group remains enabled, some step from that group must eventually occur. [Sorted Merge fairness declaration](../Demo/ApplePlatformDemo/Sources/MergeAlgorithm/SortedMerge.swift#L65)

The execution tests compare the generated result with `Set(left).union(right).sorted()`, including a run with 5,000 elements on one side and 4,000 on the other. The stepping test checks that taking one step at a time reaches the same snapshot as a complete run. [Execution tests](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/SortedMergeCorrectnessTests.swift#L25-L51) · [Stepping test](../Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/SortedMergeCorrectnessTests.swift#L53-L74)

</details>

<a id="dijkstra"></a>

## A lock that never opens

**At most one process may be in the critical section.** A lock that never lets anyone in satisfies that rule.

In Dijkstra’s mutual exclusion model, each process follows the same code. The checker can switch between processes at each modeled step. `position[process]` reads the control location derived from the process’s awaited turns. [Dijkstra model](../Examples/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L147-L167)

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

The model's fairness profile lets a process stay outside the protocol indefinitely. `DeadlockFreedom` does not claim individual starvation freedom.

## Try it in your own project

You tap **Save**, keep typing and see **Saved** just as an earlier save finishes. Is it safe to close the document?

[Work through the example in Swift Testing](GettingStarted.md). Give the checker a small editor and one rule. Find the failing order, fix the handler and keep a regression test.

| If you're interested in… | Start here |
|---|---|
| Trying SwiftUI | [Build a counter and a clock](CounterAndClock.md) |
| Building an app | [Generated machines, SwiftUI, actors and effects](GeneratedMachines.md) |
| Writing a model | [Actions, choices and control flow](ModelAuthoring.md#independent-atomic-steps) |
| Checking models together | [Members and wiring](CheckingMachinesTogether.md) |
| Connected devices | [Browse a Bluetooth peripheral](../Demo/ApplePlatformDemo/README.md#browse-a-peripheral) · [Recover from a hub reset](../Demo/ApplePlatformDemo/README.md#accessory-reset) |
| Algorithms | [Watch four sorts run](../Demo/ApplePlatformDemo/README.md#watch-four-sorts-run) · [Step through Sorted Merge](../Demo/ApplePlatformDemo/README.md#merge-two-sorted-lists) |
| Distributed systems | [Two-phase commit](../Examples/Sources/UpstreamPorts/transaction_commit/TwoPhaseCommit.swift) · [Snapshot isolation](../Examples/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift) |
