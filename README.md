# SwiftTLA

**Write your state machine in Swift. Check it. Ship it.**

SwiftTLA uses a [defined subset of Swift](Documentation/ModelAuthoring.md#language-design-rules) for executable, model-checkable state machines. Write a struct, give it actions, and say what must always be true.

The native checker explores the same generated machine your app runs. When a rule breaks, inspect the sequence of actions that led there. You can also export the model to TLA+ and check it independently with TLC.

[Get started](Documentation/GettingStarted.md) · [Install](#installation) · [Examples](#examples) · [Validation](#from-five-states-to-33-million) · [Philosophy](AGENTS.md#philosophy)

## Two buyers, one seat

While the [Ticket Office actor](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketPurchaseSession.swift) waits for Alice’s payment, Bob starts a purchase. Can they both get a ticket?

```swift
@Invariant var oneSeat: Bool { booked.count <= 1 }
```

With reservations disabled, the checker finds a double booking in four steps.

```text
oneSeat  VIOLATED · expected to hold
From booked: [], pending: [] [snapshot 0]
.begin(buyer: 1) → booked: [], pending: [1] [snapshot 1]
.begin(buyer: 2) → booked: [], pending: [2, 1] [snapshot 2]
.approve(buyer: 1) → booked: [1], pending: [2] [snapshot 3]
.approve(buyer: 2) → booked: [1, 2], pending: [] [snapshot 4]
```

The fix is one guard in `begin`. Turn on `reserveFirst` and Alice holds the seat while she pays. [Ticket Office model](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift#L13-L18)

```diff
 try require(booked.isEmpty)
 try require(!pending.contains(buyer))
+try require(!reserveFirst || pending.isEmpty)
 pending.insert(buyer)
```

[Replay the failure on a live actor](Examples/ApplePlatformExamples/README.md#ticket-office) · [See the complete model and test](Documentation/SwiftTLAInPractice.md#ticket-office)

## What can you express in SwiftTLA?

### Check that a loop finishes

The `SumSequence` port adds one item per turn. Its process awaits `accumulate()`. A pending turn commits the sum and keeps the process there. A completed turn advances it to the end of the process. [SumSequence model](Ports/Sources/UpstreamPorts/LoopInvariance/SumSequence.swift#L32-L55)

```swift
@Process("SumSequence")
static func sumSequence() async throws {
    try await accumulate()
}

@TLAName("a")
@Step private mutating func accumulate() -> Progress<Void> {
    if n <= seq.count {
        sum += seq[n - 1]
        n += 1
        return .pending
    } else {
        return .completed()
    }
}

@TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(position == .finished) }
```

`@TLAName("a")` keeps the published TLA+ action label. The model struct is marked `@Fair` (weak fairness of the whole next step). This mark supplies the scheduling assumption for the termination check.

How does an app drive a process? In the [customer example](Documentation/ModelAuthoring.md#sending-process-actions),
`try await collect()` followed by `try await finish()` makes the order part of the machine.
Sending `.finish` first throws and leaves the customer where it started.

### Check what an app asks the system to do

A camera can enter the discarding phase and still ask to save the clip. The `cancellingDiscardsTheClip` invariant checks that the only request in that phase is to discard the current clip. In the linked comparison, both SwiftTLA and TLC caught a deliberate change from `discardClip` to `keepClip`. [Camera walkthrough](Documentation/SwiftTLAInPractice.md#camera)

### Check every pair of concurrent processes

Dijkstra’s mutual exclusion model reads each process’s location as `position[process]`. Its invariant asks whether two different processes can reach the critical section together. [Dijkstra model](Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L144-L150)

```swift
@TLAName("MutualExclusion") @Invariant var mutualExclusion: Bool {
    processes.allSatisfy { first in
        processes.allSatisfy { second in
            first == second || !(position[first] == .critical && position[second] == .critical)
        }
    }
}
```

A lock that never opens satisfies this rule. [Checking progress](Documentation/SwiftTLAInPractice.md#dijkstra) asks whether anyone eventually gets in.

## From five states to 33 million

The repaired ticket office has [five reachable states and six transitions](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficePolicyTests.swift#L44-L57). Give the same native checker four processes competing for a lock and the search grows to **33 million states and 146 million labeled transitions**.

In the published comparisons, native Swift execution, TLC on generated TLA+, and TLC on the independently authored original agreed on each state’s enabled actions and destinations. Those comparisons predate the `@Process` migration, which requires its own parity checks. [Published Dijkstra specification](https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/dijkstra-mutex/DijkstraMutex.tla)

| Published comparison | Reachable states | Labeled transitions | Selected properties that held |
|---|---:|---:|---|
| [4 processes](Ports/Verification/UpstreamExamples/coverage.json#L2763-L2782) | 33,288,512 | 146,157,712 | Mutual exclusion |
| [3 processes](Ports/Verification/UpstreamExamples/coverage.json#L2741-L2760) | 90,882 | 282,807 | Mutual exclusion and `DeadlockFreedom` |

[How the comparisons work](Documentation/FiniteGraphComparison.md) · [Release qualification](Documentation/ProductionReadiness.md)

## Examples

| Explore | Swift models |
|---|---|
| Apps and devices | [Camera](Examples/ApplePlatformExamples/README.md#capture-a-clip) · [Bluetooth](Examples/ApplePlatformExamples/README.md#browse-a-peripheral) · [Ticket Office](Examples/ApplePlatformExamples/README.md#ticket-office) |
| Algorithms | [Four animated sorts](Examples/ApplePlatformExamples/README.md#watch-four-sorts-run) · [Sorted Merge](Examples/ApplePlatformExamples/README.md#merge-two-sorted-lists) |
| Consensus | [Paxos](Ports/Sources/UpstreamPorts/Paxos/TuringPaxos.swift) · [Multi-Paxos](Ports/Sources/UpstreamPorts/MultiPaxos-SMR/MultiPaxosSMR.swift) |
| Transactions | [Two-phase commit](Ports/Sources/UpstreamPorts/transaction_commit/TwoPhaseCommit.swift) · [Snapshot isolation](Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift) |
| Distributed systems | [Termination detection](Ports/Sources/UpstreamPorts/ewd840/EWD840.swift) · [NanoBlockchain](Ports/Sources/UpstreamPorts/NanoBlockchain/NanoBlockchain.swift) · [Browse the ports](Ports/README.md) |

## Run the generated Swift

Step through an algorithm with `send` or run it to completion. Both use the same generated transitions as the native checker.

```swift
var merge = try SortedMerge.Machine.makeMachine(configuration: .init(left: [1, 3], right: [3]))
try merge.send(.pick)
try merge.send(.append)
print(merge.state.merged)  // [1]
```

[Compare stepping with a complete run](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L65-L86) · [Export TLA+ and a TLC configuration](Documentation/GeneratedMachines.md#export-formal-artifacts)

## Installation

Use Swift 6.2 or newer. The examples on this page use the struct-model authoring API in this checkout. Add it as a local SwiftPM dependency and include `SwiftTLA` and `SwiftTLAMacros` in your target.

```swift
.package(name: "SwiftTLA", path: "../SwiftTLA")
```

In Xcode, select your local SwiftTLA checkout and add both products. [Complete setup instructions](Documentation/GettingStarted.md#try-it-in-swift)

## Philosophy

SwiftTLA aims for one reaction: *I cannot believe this is ordinary Swift*, and then the discovery that it really is. The machine you check is the machine you run. Ten principles guide every design, plan and review: [read the SwiftTLA philosophy](AGENTS.md#philosophy).

## Documentation

[Swift Testing walkthrough](Documentation/GettingStarted.md) · [Language guide](Documentation/ModelAuthoring.md) · [Generated machines](Documentation/GeneratedMachines.md) · [SwiftTLA in practice](Documentation/SwiftTLAInPractice.md) · [How the compiler works](Documentation/Compiler.md)
