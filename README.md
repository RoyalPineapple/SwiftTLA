# SwiftTLA

**Write your state machine in Swift. Check it. Ship it.**

SwiftTLA uses a [defined subset of Swift](Documentation/ModelAuthoring.md#language-design-rules) for executable, model-checkable state machines. Write a struct, give it actions, and say what must always be true.

The checker explores the same generated machine your app runs, and that machine runs your own compiled methods. Check a model in a Swift Testing test with one line, `let report = try await #check(Model.self)`. When a rule breaks, the test shows the sequence of actions that led there.

**Start here: the [authoring guide](Documentation/AuthoringGuide.md)** walks through every SwiftTLA word, its rules and a small example.

[Authoring guide](Documentation/AuthoringGuide.md) · [Get started](Documentation/GettingStarted.md) · [Install](#installation) · [Examples](#examples) · [Philosophy](AGENTS.md#philosophy)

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
 try #when(booked.isEmpty)
 try #when(!pending.contains(buyer))
+try #when(!reserveFirst || pending.isEmpty)
 pending.insert(buyer)
```

[Replay the failure on a live actor](Examples/ApplePlatformExamples/README.md#ticket-office) · [See the complete model and test](Documentation/SwiftTLAInPractice.md#ticket-office)

## What can you express in SwiftTLA?

### Check that a loop finishes

A `@Process` is an ordinary Swift `async` function. Each `await` of a `@Step` method is one atomic turn, and a plain Swift loop repeats a turn. [Sorted Merge](Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift) asks whether its loop always finishes:

```swift
@Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
```

A temporal claim needs a fairness assumption, written on the thing that is fair: `@Fair` on an action, a process or the model, or a `@Fairness` group of actions, as Sorted Merge does. [Processes](Documentation/ModelAuthoring.md#processes) · [Fairness](Documentation/ModelAuthoring.md#fairness-and-symmetry)

### Check machines together

A phone, a device and a server are three models. One more model holds them as members and wires each output to an input. Checking the outer model checks every claim of every member. [Checking machines together](Documentation/CheckingMachinesTogether.md)

### Check what an app asks the system to do

A camera can enter the discarding phase and still ask to save the clip. The `cancellingDiscardsTheClip` invariant checks that the only request in that phase is to discard the current clip. The checker catches a deliberate change from `discardClip` to `keepClip`. [Camera walkthrough](Documentation/SwiftTLAInPractice.md#camera)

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

## Examples

| Explore | Swift models |
|---|---|
| Apps and devices | [Camera](Examples/ApplePlatformExamples/README.md#capture-a-clip) · [Bluetooth](Examples/ApplePlatformExamples/README.md#browse-a-peripheral) · [Ticket Office](Examples/ApplePlatformExamples/README.md#ticket-office) |
| Algorithms | [Four animated sorts](Examples/ApplePlatformExamples/README.md#watch-four-sorts-run) · [Sorted Merge](Examples/ApplePlatformExamples/README.md#merge-two-sorted-lists) |
| Consensus | [Paxos](Ports/Sources/UpstreamPorts/Paxos/TuringPaxos.swift) · [Multi-Paxos](Ports/Sources/UpstreamPorts/MultiPaxos-SMR/MultiPaxosSMR.swift) |
| Transactions | [Two-phase commit](Ports/Sources/UpstreamPorts/transaction_commit/TwoPhaseCommit.swift) · [Snapshot isolation](Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift) |
| Distributed systems | [Termination detection](Ports/Sources/UpstreamPorts/ewd840/EWD840.swift) · [NanoBlockchain](Ports/Sources/UpstreamPorts/NanoBlockchain/NanoBlockchain.swift) · [Browse the ports](Ports/README.md) |

## Run the generated Swift

Take one step at a time with `step`, or let `send` run the machine until it is idle. Both run the same methods as the checker.

```swift
var merge = try SortedMerge.Machine.makeMachine(configuration: .init(left: [1, 3], right: [3]))
try merge.step(.pick)
try merge.step(.append)
print(merge.state.merged)  // [1]
```

[Compare stepping with a complete run](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L65-L86)

## Installation

Use Swift 6.2 or newer. Add this checkout as a local SwiftPM dependency. Include `SwiftTLA` and `SwiftTLAMacros` in the target with your model, and `SwiftTLATesting` in its test target.

```swift
.package(name: "SwiftTLA", path: "../SwiftTLA")
```

In Xcode, select your local SwiftTLA checkout and add both products. [Complete setup instructions](Documentation/GettingStarted.md#try-it-in-swift)

## Philosophy

SwiftTLA aims for one reaction: *I cannot believe this is ordinary Swift*, and then the discovery that it really is. The machine you check is the machine you run. Ten principles guide every design, plan and review: [read the SwiftTLA philosophy](AGENTS.md#philosophy).

## Documentation

[Authoring guide](Documentation/AuthoringGuide.md) (read this first) · [Swift Testing walkthrough](Documentation/GettingStarted.md) · [Language reference](Documentation/ModelAuthoring.md) · [Checking machines together](Documentation/CheckingMachinesTogether.md) · [Generated machines](Documentation/GeneratedMachines.md) · [SwiftTLA in practice](Documentation/SwiftTLAInPractice.md) · [How the compiler works](Documentation/Compiler.md)
