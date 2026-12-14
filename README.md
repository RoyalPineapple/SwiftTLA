# SwiftTLA

### Formal design in Swift

**Run the design you checked.**

SwiftTLA is a Swift library for modeling algorithms, application workflows and concurrent systems. Its compiler generates executable Swift and a TLA+ model from a single specification.

Explore reachable states, discover counterexamples and replay them through the same Swift API your app uses.

[Get started](Documentation/GettingStarted.md) · [Install](#installation) · [Examples](#examples) · [Validation](#from-five-states-to-33-million)

## Two buyers, one seat

While the [Ticket Office actor](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketPurchaseSession.swift) waits for Alice’s payment, Bob starts a purchase. Can they both get a ticket?

```swift
Invariant("oneSeat") { state.booked.count <= 1 }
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

The fix is one guard in [`begin`](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift#L25-L30). Turn on `reserveFirst` and Alice holds the seat while she pays.

```diff
 Guard(state.booked.isEmpty)
 Guard(!state.pending.contains(buyer))
+Guard(!config.reserveFirst || state.pending.isEmpty)
 state.pending.set(state.pending.inserting(buyer))
```

[Replay the failure on a live actor](Examples/ApplePlatformExamples/README.md#ticket-office) · [See the complete model and test](Documentation/SwiftTLAInPractice.md#ticket-office)

## What can you express in SwiftTLA?

### Check that a loop finishes

[Sorted Merge](Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift#L45-L103) combines two sorted lists, keeping each distinct value once. A labeled step appends the next value and jumps back to the loop. A temporal property requires the algorithm to finish.

```swift
Do(Action.append) {
    state.merged.append(state.candidate)
    Goto(Action.pick)
}

Eventually("terminates", Finished())
```

Under weak fairness, the checker [confirmed termination for all 400 pairs](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L126-L139) of sorted lists of length zero through three over `{0, 1, 2}`, including repeats.

### Check what an app asks the system to do

A camera can enter the right state and still ask to save a clip you discarded. This [camera invariant](Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L167-L169) checks the request itself.

```swift
let cancellingDiscardsTheClip = Invariant {
    state.phase != .discarding ||
        effects.discardClip(attempt: state.currentAttempt).wasOnlyRequest
}
```

We deliberately changed `discardClip` to `keepClip`. [Both SwiftTLA and TLC caught it](Documentation/SwiftTLAInPractice.md#camera).

### Check every pair of concurrent processes

In [Dijkstra’s mutual exclusion algorithm](Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L73-L88), each process runs the same code. `At` asks where a process is in that code. Can two different processes ever reach the critical section together?

```swift
Invariant("MutualExclusion") {
    config.processes.allSatisfy { first in
        config.processes.allSatisfy { second in
            first == second ||
                !(At(Action.Label.critical, first) && At(Action.Label.critical, second))
        }
    }
}
```

A lock that never opens satisfies this rule. [Checking progress](Documentation/SwiftTLAInPractice.md#dijkstra) asks whether anyone eventually gets in.

## From five states to 33 million

The repaired ticket office has [five reachable states and six transitions](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficePolicyTests.swift#L44-L57). Give the same native checker four processes competing for a lock and the search grows to **33 million states and 146 million labeled transitions**.

We compared native Swift execution with TLC, the TLA+ model checker, running both the generated TLA+ and the [independently authored original](https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/dijkstra-mutex/DijkstraMutex.tla). **All three agreed** on which actions were possible in each state and where each action led.

| Published comparison | Reachable states | Labeled transitions | Selected properties that held |
|---|---:|---:|---|
| [4 processes](Ports/Verification/UpstreamExamples/coverage.json#L2662-L2682) | 33,288,512 | 146,157,712 | Mutual exclusion |
| [3 processes](Ports/Verification/UpstreamExamples/coverage.json#L2640-L2660) | 90,882 | 282,807 | Mutual exclusion and `DeadlockFreedom` |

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

Use Swift 6.2 or newer. For SwiftPM, add this package dependency and include `SwiftTLA` and `SwiftTLAMacros` in your target.

```swift
.package(
    url: "https://github.com/RoyalPineapple/SwiftTLA.git",
    revision: "d11c2c033e66fa80a912e952582fccfddb33e680"
)
```

In Xcode, use **Add Package Dependencies** with the same URL, revision and products. SwiftTLA is in development. This [revision was tested on macOS and Ubuntu](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49145511503) and includes the public replay API.

## Documentation

[Swift Testing walkthrough](Documentation/GettingStarted.md) · [Language guide](Documentation/DSLDesign.md) · [Generated machines](Documentation/GeneratedMachines.md) · [SwiftTLA in practice](Documentation/SwiftTLAInPractice.md) · [How the compiler works](Documentation/Compiler.md)
