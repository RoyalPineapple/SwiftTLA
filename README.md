# SwiftTLA

**SwiftTLA brings the Temporal Logic of Actions to Swift.** Describe what your app can do and what must stay true, in ordinary Swift. We check our answers against TLA+, the industry standard.

> **Pre-alpha.** SwiftTLA changes often and in big ways. Until 1.0 there is no backward compatibility: any commit can rename, change or remove what your models and tests use, with no deprecation period.

Write a struct in a [defined subset of Swift](Documentation/ModelAuthoring.md#language-design-rules), give it actions, and say what must always be true and what must eventually happen. The checker explores the same Swift values and calls the same compiled methods as your app. Check a model in a Swift Testing test with one line, `let report = try await #check(Model.self)`. A check covers every state within the sizes you choose, such as how many buyers or messages. When a rule breaks, the test shows the sequence of actions that led there.

The [`SwiftTLAGate` build plugin](Documentation/GettingStarted.md#try-it-in-swift) also writes each model as a TLA+ specification, so TLC, the standard TLA+ model checker, can check it independently.

**Start here: the [authoring guide](Documentation/AuthoringGuide.md)** walks through every SwiftTLA word, its rules and a small example.

[Authoring guide](Documentation/AuthoringGuide.md) · [The Infinite Deli](Documentation/WhatsTrueOverTime.md) · [Get started](Documentation/GettingStarted.md) · [Install](#installation) · [Upgrade](#upgrading-to-owned-execution) · [Examples](#examples) · [Philosophy](AGENTS.md#philosophy)

## The Infinite Deli

There’s a line out the door. Does everyone who pays get a sandwich?

No test can answer that: a test stops, and the question is about forever. Say it as a computed `Bool`: however busy it gets, the line empties.

```swift
@TLAModel
struct Deli {
    @Outputs enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }

    private(set) var nextTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { nextTicket - nowServing }

    @Action mutating func pay() throws {
        try #when(nextTicket < 5, "Sold out for today")
        nextTicket += 1
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0, "Nobody is waiting")
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
    }

    @AlwaysEventually var lineEmpties: Bool { waiting == 0 }
}
```

```text
Deli violated lineEmpties.

Trace
  0. start: nextTicket: 0, nowServing: 0
  1. pay: nextTicket: 0 → 1  ← the cycle starts here
  2. the state stays: no field changed
  From state 1 on, nothing happens: the state stays as it is forever.
  `pay` stays possible here and is never taken. If it is sure to happen, mark it `@Fair`.
  `serve` stays possible here and is never taken. If it is sure to happen, mark it `@Fair`.
```

One customer pays, and the deli just sits there: nothing makes anyone call `serve()`. Make the counter the deli’s own process and the line empties. [The Infinite Deli](Documentation/WhatsTrueOverTime.md) builds the whole deli one check at a time, then lets the customers keep coming.

## Two buyers, one seat

While the [Ticket Office actor](Demo/Models/Sources/TicketBooking/TicketPurchaseSession.swift) waits for Alice’s payment, Bob starts a purchase. Can they both get a ticket?

```swift
@Invariant var oneSeat: Bool { booked.count <= 1 }
```

With reservations disabled, the checker finds a double booking in four steps.

```text
TicketOffice violated oneSeat.

Trace
  0. start: booked: [], pending: []
  1. begin(buyer: 1): pending: [] → [1]
  2. begin(buyer: 2): pending: [1] → [1, 2]
  3. approve(buyer: 1): booked: [] → [1], pending: [1, 2] → [2]
  4. approve(buyer: 2): booked: [1] → [1, 2], pending: [2] → []
```

The fix is one guard in `begin`. Turn on `reserveFirst` and Alice holds the seat while she pays. [Ticket Office model](Demo/Models/Sources/TicketBooking/TicketOffice.swift#L16-L21)

```diff
 try #when(booked.isEmpty, "The seat is already booked")
 try #when(!pending.contains(buyer), "This buyer is already waiting for approval")
+try #when(!reserveFirst || pending.isEmpty, "Another buyer holds the reservation")
 pending.insert(buyer)
```

[See the complete model and test](Documentation/SwiftTLAInPractice.md#ticket-office)

## What can you express in SwiftTLA?

### Check that a loop finishes

A `@Process` is an ordinary Swift `async` function. Each `await` of a `@Step` method is one atomic turn, and a plain Swift loop repeats a turn. [Sorted Merge](Demo/Models/Sources/MergeAlgorithm/SortedMerge.swift) asks whether its loop always finishes:

```swift
@Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
```

A process has weak fairness by default. Use `@Fair(.strong)` for strong fairness or `@Unfair` to remove fairness from a step. Sorted Merge uses a `@Fairness` group. [Processes](Documentation/ModelAuthoring.md#processes) · [Fairness](Documentation/ModelAuthoring.md#fairness-and-symmetry)

### Check machines together

A phone, a device and a server are three models. One more model holds them as members and wires each output to an input. Checking the outer model checks every claim of every member. [Checking machines together](Documentation/CheckingMachinesTogether.md)

### Check what an app asks the system to do

A camera can enter the discarding phase and still ask to save the clip. The `discardingDiscardsTheClip` invariant checks that the only request in that phase is to discard the current clip. The checker catches a deliberate change from `discardClip` to `keepClip`. [Camera walkthrough](Documentation/SwiftTLAInPractice.md#camera)

### Check every pair of concurrent processes

Dijkstra’s mutual exclusion model reads each process’s location as `position[process]`. Its invariant asks whether two different processes can reach the critical section together. [Dijkstra model](Examples/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L148-L154)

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
| Apps and devices | [Camera](Demo/Models/README.md#capture-a-clip) · [Bluetooth](Demo/Models/README.md#browse-a-peripheral) · [Ticket Office](Demo/Models/README.md#ticket-office) |
| Algorithms | [Four animated sorts](Demo/Models/README.md#watch-four-sorts-run) · [Sorted Merge](Demo/Models/README.md#merge-two-sorted-lists) |
| Consensus | [Paxos](Examples/Sources/UpstreamPorts/Paxos/TuringPaxos.swift) · [Multi-Paxos](Examples/Sources/UpstreamPorts/MultiPaxos-SMR/MultiPaxosSMR.swift) |
| Transactions | [Two-phase commit](Examples/Sources/UpstreamPorts/transaction_commit/TwoPhaseCommit.swift) · [Snapshot isolation](Examples/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift) |
| Distributed systems | [Termination detection](Examples/Sources/UpstreamPorts/ewd840/EWD840.swift) · [NanoBlockchain](Examples/Sources/UpstreamPorts/NanoBlockchain/NanoBlockchain.swift) · [Browse the ports](Examples/README.md) |

## Run the generated Swift

Take one step at a time with `step`, or let `send` run the machine until it is idle. Both run the same methods as the checker.

```swift
var merge = try SortedMerge(configuredWith: .init(left: [1, 3], right: [3]))
try merge.step(.pick)
try merge.step(.append)
print(merge.merged)  // [1]
```

Use the same initializer for a model that owns or links other models. For a model called `Home`, `try Home(configuredWith: settings)` returns a `Home`. If a model has several legal starts, use `try Home(using: &rng)` to control the draw, or `try Home(configuredWith: settings, using: &rng)` when it takes settings. Send inputs to that value directly. Copies keep their own pending messages.

[Compare stepping with a complete run](Demo/Models/Tests/DemoModelsTests/SortedMergeCorrectnessTests.swift#L53-L74)

## Installation

Use Swift 6.2 or newer. Add this checkout as a local SwiftPM dependency.

```swift
.package(name: "SwiftTLA", path: "../SwiftTLA")
```

On Swift 6.2, write `@SwiftTLA.In(1...2) buyer: Int` on action and process parameters. That selects the parameter wrapper even when the `@In` configuration macro is also in scope.

Add `SwiftTLA`, `SwiftTLAMacros` and the `SwiftTLAGate` build plugin to the target that declares your models. Add `SwiftTLATesting` to the test target.

```swift
.target(
    name: "MyModels",
    dependencies: [
        .product(name: "SwiftTLA", package: "SwiftTLA"),
        .product(name: "SwiftTLAMacros", package: "SwiftTLA")
    ],
    plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
)
```

The plugin checks the whole target and writes TLA+ files during the build. `#check` needs the matching Swift declarations generated by the plugin. [Complete setup instructions](Documentation/GettingStarted.md#try-it-in-swift)

## Upgrading to owned execution

**Recheck models that use links.** A receiver can now accept a queued request while an internal step is enabled. An internal call may also supply a value outside the external `@In` domain. If finishing one operation before starting another matters, guard that action with `#when`. The two scheduling changes affected 37 graphs in our comparison of 195 compositions and `SettlementDesk`. A previously unreachable state or a different first counterexample can now appear.

**Check each model target.** Add [the SwiftTLAGate build plugin](#installation) to every target that declares models, including libraries. The plugin generates Swift bindings and TLA+ together. Missing bindings now fail compilation. Import shared declarations through ordinary Swift modules.

**Update callers.** Keep the authored value itself instead of a generated `Model.Machine`, `State` or `Snapshot`. Use the [model initializers](#run-the-generated-swift) and call `step` or `send` on that value. Code that wrapped a composed snapshot in `SystemMachine(snapshot:)` can use the snapshot directly. For shared library helpers, use `@TLALibrary` in place of the old `TLALinkage.source` entry point. In tests, `#check` accepts test parameters and selects the union of `claims:` and `failing:`. Omit both to select all claims.

**If you implement `StateMachine` by hand**, replace the separate `hasActionConstraint` flag and method with the required static `_actionConstraint` predicate. Return `nil` for an unconstrained machine. The checker derives the flag from this declaration and diagnoses a named constraint with no predicate. The compiler handles this for `@TLAModel` declarations.

**Review delivery and lifetime assumptions.** The runtime uses `Driver` and `Mailbox` for ordered delivery, `LeasePool` to distinguish a retired recipient from its replacement, and `Continuations` to route responses to outstanding calls. `LiveExecution` decides when a live run accepts input, settles or stops. Keep declaring models with `@TLAModel`. The compiler supplies the `LiveMachine` conformance for application execution.

## Philosophy

SwiftTLA aims for one reaction: *I cannot believe this is ordinary Swift*, and then the discovery that it really is. The machine you check is the machine you run. Ten principles guide every design, plan and review: [read the SwiftTLA philosophy](AGENTS.md#philosophy).

## Documentation

[Authoring guide](Documentation/AuthoringGuide.md) (read this first) · [Swift Testing walkthrough](Documentation/GettingStarted.md) · [Language reference](Documentation/ModelAuthoring.md) · [Checking machines together](Documentation/CheckingMachinesTogether.md) · [Generated machines](Documentation/GeneratedMachines.md) · [SwiftTLA in practice](Documentation/SwiftTLAInPractice.md) · [How the compiler works](Documentation/Compiler.md)
