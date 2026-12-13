# SwiftTLA

### Formal design, in Swift.

Design an app workflow, write an algorithm or model a concurrent protocol. Say what must never happen and what must eventually happen. Let SwiftTLA look for a sequence of events that breaks those rules.

**Design it once. Check it. Run it.**

[Get started in Swift](Documentation/GettingStarted.md) · [Install with SwiftPM or Xcode](Documentation/GettingStarted.md#try-it-in-swift) · [Run the macOS apps](Examples/ApplePlatformExamples/README.md)

SwiftTLA brings the ideas behind TLA+ and PlusCal to Swift. Describe your system in a `#spec` using Swift types. The compiler generates the transition code that **both your app and the native checker run**. You can also export the model to TLA+ and check it independently with TLC, the TLA+ model checker.

```mermaid
flowchart TD
    Model["Your Swift model"] --> Compiler["SwiftTLA compiler"]
    Compiler --> Swift["Generated Swift"]
    Compiler --> Formal["TLA+ module and configuration"]
    Swift --> App["Your app"]
    Swift --> Native["Native model checker"]
    Formal --> TLC["TLC model checker"]
```

In a test, you choose a sequence of actions. In an exhaustive check, SwiftTLA starts from the selected initial states, tries the enabled actions and keeps exploring each new state it discovers. If a safety rule fails, you get a **counterexample** — a starting state and the steps that broke the rule.

| What would you like to find out? | Explore the Swift |
|---|---|
| Can a late save acknowledgment hide a newer edit? | [Draft Save · find and replay the failure](Documentation/DraftSaveWalkthrough.md) · [Try a shadow pilot](Documentation/Adoption.md) |
| Can the camera ask to save a clip I discarded? | [Camera · callbacks and effects](#camera) |
| Can two people buy the last seat from the same Swift actor? | [Ticket Office · actor reentrancy](#ticket-office) |
| Which sequence leaves an accessory connected to a powered-off hub? | [Replay a counterexample](#replay-a-counterexample) |
| Can a merge finish with a sorted result and still lose data? | [Sorted Merge · loops and termination](#sorted-merge) |
| Can two processes enter a critical section together? Will anyone get in? | [Dijkstra · concurrency and fairness](#dijkstra) |

**Try it on macOS or Linux.** The native checker runs entirely in Swift. You can follow the [Swift Testing walkthrough](Documentation/GettingStarted.md) without Java, camera hardware or prior experience with TLA+. To run the example apps, open [the examples in this checkout](Examples/ApplePlatformExamples/README.md#run-the-examples-as-apps).

## Camera

You tap **Discard Recording**. The [SwiftUI button](Examples/ApplePlatformExamples/Sources/AVPipelineExample/AVPipelineExampleApp.swift#L94-L97) sends one action.

```swift
Button("Discard Recording", role: .destructive) {
    send(.cancelRecording)
}
```

Both **Stop and Save** and **Discard Recording** ask AVFoundation to stop the writer. It finishes asynchronously. By the time the callback arrives, the app needs to remember which recording finished and what you wanted to do with it.

```mermaid
flowchart TD
    R["Recording"] -->|Stop and Save| S["Stopping"]
    R -->|Discard Recording| C["Cancelling"]
    R -->|Writer finishes| K["Saving · keepClip"]
    S -->|Writer finishes| K
    C -->|Writer finishes| D["Discarding · discardClip"]
```

*Selected paths through the [camera workflow](Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L80-L103). Each final box shows the new phase and the request made on that step.*

Here’s how the model handles a successful writer callback. The first `Guard` rejects [a late callback from recording 7 during recording 8](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/CameraAdoptionProofTests.swift#L121-L170). The second checks the phase.

```swift
let writerFinished = Do(Action.Label.writerFinished, over: attempts) { attempt in
    Guard(attempt == state.currentAttempt)
    Guard(state.phase == .recording || state.phase == .stopping || state.phase == .cancelling)
    If(state.phase == .cancelling) {
        state.phase.set(Phase.discarding)
        effects.discardClip(attempt: attempt)
    } else: {
        state.phase.set(Phase.saving)
        effects.keepClip(attempt: attempt)
    }
}
```

In the same declaration, require that discarding requests exactly one operation, `discardClip` for the current attempt. An **invariant** is a rule that must hold initially and after every step.

```swift
let cancellingDiscardsTheClip = Invariant {
    state.phase != .discarding ||
        effects.discardClip(attempt: state.currentAttempt).wasOnlyRequest
}
```

### Right phase, wrong request

The [regression test](Tests/SwiftTLATests/TransitionEffectDeliveryTests.swift#L54-L82) deliberately changes one line in a copy of the model.

```diff
 state.phase.set(Phase.discarding)
- effects.discardClip(attempt: attempt)
+ effects.keepClip(attempt: attempt)
```

Checking `phase` alone would miss this. The checker found a callback that leaves the camera in `discarding` while requesting **`keepClip`**. Here’s the [recorded failing step](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49094861804/job/151019467790), wrapped for readability.

```text
Swift: .writerFinished(attempt: 1)
  → currentAttempt: 1, lastFailedAttempt: 0, lastSavedAttempt: 0,
    phase: discarding, previewedItem: 0 [snapshot 8]
  · requested keepClip(attempt: 1)
```

TLC found the same violation in the exported TLA+.

| Camera model | Native Swift | TLC |
|---|---|---|
| Original | Search exhausted | Check completed |
| One-line change | `cancellingDiscardsTheClip` violated | Same invariant violated |

<details>
<summary>Inspect the recorded Swift and TLC results</summary>

The test reads the final action and requested effect from TLC's counterexample. These are the two lines it printed for the protocol-based camera, with CI timestamps removed.

```text
Swift: .writerFinished(attempt: 1) → currentAttempt: 1, lastFailedAttempt: 0, lastSavedAttempt: 0, phase: discarding, previewedItem: 0 [snapshot 8] · requested keepClip(attempt: 1)
TLC: ["location": ["beginLine": 28, "endColumn": 3373, "beginColumn": 770, "endLine": 28, "module": "CameraWorkflow"], "name": "writerFinished", "context": ["attempt": 1], "parameters": ["attempt"]] requested [["keepClip(attempt:)", [[0, 1, "", 0]]]]
```

The [test](Tests/SwiftTLATests/TransitionEffectDeliveryTests.swift#L134-L157) checks the invariant, writer action, request count, name and attempt. [Run 49094861804](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49094861804/job/151019467790) exercised both protocol and enum effect declarations.

</details>

### From the checker to the app

```swift
let scenario = CameraChecks.cameraStart
let report = try scenario.checkReport(maximumStates: 256)
```

The [camera scenario](Examples/ApplePlatformExamples/Sources/AVPipeline/CameraChecks.swift#L8-L15) uses two attempt IDs and two media IDs. The [check](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/CameraAdoptionProofTests.swift#L31-L54) explored every reachable state, reached all five goals and satisfied the rule for returning to live preview. The 256-state limit is a budget. A search that hits the limit with work left is incomplete.

The app connects the generated machine to its AVFoundation driver. The driver checks that a playback notification belongs to the current player and dispatches the close in the same main actor turn. [Camera app](Examples/ApplePlatformExamples/Sources/AVPipelineExample/Camera.swift) · [AVFoundation driver](Examples/ApplePlatformExamples/Sources/AVPipelineExample/CameraDriver.swift)

The app runs the same transition code with [larger limits](Examples/ApplePlatformExamples/Sources/AVPipeline/CameraLiveMachine.swift). The check covers the requests made within the selected bounds. Whether a file actually disappears depends on the [driver](Examples/ApplePlatformExamples/Sources/AVPipelineExample/CameraDriver.swift#L113-L150) and the file system.

### Swift and TLA+ side by side

While recording, the user should be able to choose either **Stop and Save** or **Discard Recording**. Here’s that rule in [Swift](Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L158-L160) and in the exported TLA+ module.

<table>
<tr><th align="left">Authored Swift</th><th align="left">Generated TLA+</th></tr>
<tr>
<td valign="top"><pre><code>let recordingOffersSaveAndDiscard = Invariant {
    state.phase != .recording ||
        (stopRecording.enabled &amp;&amp;
         cancelRecording.enabled)
}</code></pre></td>
<td valign="top"><pre><code>recordingOffersSaveAndDiscard ==
    (IF (phase /= &quot;recording&quot;)
     THEN TRUE
     ELSE (IF ENABLED stopRecording
           THEN ENABLED cancelRecording
           ELSE FALSE))</code></pre></td>
</tr>
</table>

`ENABLED` asks whether an action is possible. The rule leaves the choice to the user. The [exported configuration](Documentation/GeneratedMachines.md#export-formal-artifacts) tells TLC which behavior and properties to check.

*The TLA+ excerpt comes from a separate camera export, with whitespace adjusted.*

## Ticket Office

**Can two people buy the last seat from the same Swift actor?**

Alice starts buying a ticket. The seat is available, so the office asks for payment. While Alice waits for approval, Bob tries to buy it too.

The actor handles one step at a time. At `await`, another caller can enter. If the office only checks that the seat is unsold, both customers can leave with a ticket.

```mermaid
sequenceDiagram
    participant A as Alice
    participant O as Ticket Office
    participant B as Bob
    A->>O: Begin purchase
    Note over O: Seat available · Alice awaits payment
    B->>O: Begin purchase
    Note over O: Seat still available
    O-->>B: Payment approved · ticket confirmed
    O-->>A: Payment approved · ticket confirmed
    Note over O: One seat, two owners
```

*The [actor test](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficeTests.swift) deliberately lets Bob finish during Alice’s wait. Both payments are simulated.*

### Let the checker find the race

The model splits the purchase at the suspension point. `begin` puts the buyer in `pending`. The app's purchase session sends the generated machine's actions on each side of `await`. It remembers which hold owns the payment request, so a late reply cannot approve or release a replacement hold. [Model](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift) · [Purchase session](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketPurchaseSession.swift)

```swift
let office = try TicketOffice.PurchaseSession(configuration: .init(reserveFirst: false))
try await office.purchase(for: 1) { true } // Simulate payment approval.
```

The checker needs one rule.

```swift
Invariant("oneSeat") { state.booked.count <= 1 }
```

The native checker chooses the order of the actions. With reservations off it found this path.

```text
COUNTEREXAMPLE
oneSeat  VIOLATED · expected to hold
From booked: [], pending: [] [snapshot 0]
.begin(buyer: 1) → booked: [], pending: [1] [snapshot 1]
.begin(buyer: 2) → booked: [], pending: [2, 1] [snapshot 2]
.approve(buyer: 1) → booked: [1], pending: [2] [snapshot 3]
.approve(buyer: 2) → booked: [1, 2], pending: [] [snapshot 4]
```

Buyer 1 is Alice and buyer 2 is Bob. This time Alice’s payment finished first. Either payment order can sell the same seat twice.

### Hold the seat before awaiting payment

The fix belongs in `begin`. Check for an existing hold and claim the seat in one actor step.

```swift
Do(Action.Label.begin, over: buyers) { buyer in
    Guard(state.booked.isEmpty)
    Guard(!state.pending.contains(buyer))
    Guard(!config.reserveFirst || state.pending.isEmpty)
    state.pending.set(state.pending.inserting(buyer))
}
```

With `reserveFirst` enabled, the first pending payment holds the seat. A decline releases it. Approval turns the hold into a booking.

| Policy | Native check of `oneSeat` | Same two purchases on the actor |
|---|---|---|
| No reservation | Double booking in four steps | Alice and Bob both booked |
| Reserve before payment | All five states and six transitions explored. No double booking | Alice booked. Bob turned away |

**Try it in the [Ticket Office app](Examples/ApplePlatformExamples/README.md#ticket-office).** Select **No reservation** and click **Replay counterexample**. Each click sends one action to the live actor. Use **Next step** to follow the highlighted trace until seat A1 shows both names.

You can also try your own order. Start both purchases before approving either payment. Now select **Reserve before payment** and try again. Starting Alice’s purchase disables Bob’s button until she declines. If she pays, the seat is hers.

The switch resets the office and reruns the checker with the same configuration. The app shows how the guard changes and uses the [actor’s enabled actions](Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOfficeDemo.swift) to decide which buttons you can press.

The search starts with an empty office and covers two buyers, one seat and the modeled payment outcomes. A sold seat is a valid stopping point, so deadlock checking is off. The [tests](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/TicketOfficeTests.swift) replay the checker’s trace on a fresh actor and exercise declines and cancellation separately.

## Replay a counterexample

In the [Accessory Reset app](Examples/ApplePlatformExamples/README.md#accessory-reset), a hub and an accessory exchange messages. Once both queues are empty, a connected accessory should have a powered hub.

The [checker found a **four-step failure**](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/AccessoryResetPairTests.swift#L6-L20) starting with the hub off and the accessory disconnected.

| Step | What happens |
|---|---|
| 1–2 | The hub powers on and the accessory queues a connection request. These two steps can occur in either order. |
| 3 | The hub receives the request. The accessory is connected. |
| 4 | The hub resets without notifying the accessory. Both queues are empty. The accessory still reports a connection. |

Set a breakpoint inside the replay closure and follow the recorded actions through `send`. The [regression test](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/AccessoryResetPairTests.swift#L15-L28) also reproduces the failure through the app’s public API.

```swift
let replay = try witness.replay(from: broken.interleaving) { try $0.send($1) }
let events: [App.Action] = [.hub(.powerOn), .accessory(.connect), .hub(.reset)]
for event in events { try broken.send(event) }
XCTAssertEqual(broken.interleaving.snapshot, replay.machine.snapshot)
XCTAssertFalse(broken.state.hub.powered)
XCTAssertTrue(broken.state.accessory.connected)
```

Why three app actions for four checked steps? The app delivers the request during `connect`. The checker can schedule delivery separately. The test compares the **complete snapshots** at the end of both paths, including the queues.

[Install the reset notification](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/AccessoryResetPairTests.swift#L30-L52) and check again. The checker explored every state reachable from the repaired start and found no violation of `AccessoryNeedsPower`. Repeating the same three app actions left the hub off and the accessory disconnected.

## Sorted Merge

Merge `[1]` and `[2]`. Suppose the result is `[1]`. It’s sorted. It has no duplicates. **It’s missing the 2.**

[Sorted Merge](Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift#L12-L106) takes two sorted lists and emits each distinct value once. You can [step through it in SwiftUI](Examples/ApplePlatformExamples/README.md#merge-two-sorted-lists) or run the generated algorithm to completion.

<details>
<summary>See how the Swift types, @TLAModel and #spec fit together</summary>

The configuration holds the inputs. The state holds the two cursors, the current candidate and the output. This excerpt folds the input assumptions and the body of the algorithm for space.

```swift
@TLAModel
public enum SortedMerge {
    public struct Configuration: Sendable {
        public let left: [Int]
        public let right: [Int]
    }

    public struct State {
        public var leftTaken = 0
        public var rightTaken = 0
        public var candidate = 0
        public var merged: [Int] = [Int]()
    }

    public enum Action: String, CaseIterable, Sendable {
        case pick
        case finish
        case append
        case Terminating
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            // … input assumptions …

            Algorithm("SortedMerge", fairness: .weak) {
                // … steps and properties …
            }
        }
    }
}
```

`Terminating` is the model’s self-loop after the algorithm has finished. [Run to completion](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L22-L35) stops at the end of the algorithm.

</details>

The loop picks the smaller next value. If the output is empty or the value differs from the previous one, the algorithm takes this step.

```swift
Do(Action.append) {
    state.merged.append(state.candidate)
    Goto(Action.pick)
}
```

What happens if the loop stops as soon as *either* input runs out? The [defective version](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeDefectFixtures.swift#L30) changes one operator.

```diff
- While(Action.pick, state.leftTaken < config.left.count || state.rightTaken < config.right.count) {
+ While(Action.pick, state.leftTaken < config.left.count && state.rightTaken < config.right.count) {
```

```mermaid
flowchart TD
    Inputs["Left [1] · Right [2]"] --> First["Pick and append 1"]
    First -->|Original loop| Next["Pick and append 2"]
    Next --> Good["Finished · [1, 2]"]
    First -->|Defective loop| Bad["Finished · [1] · missing 2"]
    style Bad fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
```

*Two versions of the algorithm on the same inputs. Each path condenses several steps.*

The checker [found exactly one violation](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L160-L173). The output was strictly increasing, but the finished merge didn’t contain every input value.

```swift
Invariant("finishedMergeHoldsEveryInputValue") {
    !Finished() || (
        IntRange(1, through: config.left.count).allSatisfy { index in
            state.merged.contains(config.left[index])
        }
        && IntRange(1, through: config.right.count).allSatisfy { index in
            state.merged.contains(config.right[index])
        }
    )
}
Eventually("terminates", Finished())
```

`Finished()` lets a partial merge omit values it hasn’t reached yet. `Eventually` requires the algorithm to finish. The [weak fairness assumption](Examples/ApplePlatformExamples/Sources/MergeAlgorithm/SortedMerge.swift#L45-L46) means the algorithm gets to take a step if it stays enabled.

With the original loop, the native checker **explored every reachable state for all 400 input pairs** and reported termination for each.

<details>
<summary>Which inputs did we check? How did we test larger lists?</summary>

The [exhaustive test](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L126-L139) takes all 20 sorted lists of length zero through three over `{0, 1, 2}`, including repeats, and tries all 20 × 20 combinations.

The [execution tests](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L22-L63) separately compare the generated result with `Set(left).union(right).sorted()`, including a run with 5,000 elements on one side and 4,000 on the other. The [stepping test](Examples/ApplePlatformExamples/Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift#L65-L86) checks that individual calls to `send` reach the same snapshot as `runToCompletion`. [See the test run →](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49094861804/job/151019467667)

</details>

## Dijkstra

**At most one process may be in the critical section.** A lock that never lets anyone in satisfies that rule.

In [Dijkstra’s mutual exclusion algorithm](Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L73-L88), each process follows the same code. The checker can switch between processes at each modeled step. `At` asks where a process is in its code.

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

That’s **safety**. What about **progress**? When a process is trying to enter, [this rule](Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift#L155-L166) requires that *some* process eventually reach the critical section.

```swift
LeadsTo("DeadlockFreedom",
    !At(Action.Label.releaseClaim, selfID)
        && !At(Action.Label.withdrawIntent, selfID)
        && !At(Action.Label.nonCritical, selfID),
    config.processes.contains { member in At(Action.Label.critical, member) }
)
```

That word *some* matters. This rule alone allows one process to starve while others take turns.

With four processes, different orders of execution produced **33,288,512 reachable states**. The checker explored the transitions between them. The progress check used three processes and weak fairness, allowing a process to remain outside the protocol.

| Published check | Reachable states | Labeled transitions | Result |
|---|---:|---:|---|
| [4 processes · safety](Ports/Verification/UpstreamExamples/coverage.json#L2662-L2682) | 33,288,512 | 146,157,712 | Mutual exclusion held |
| [3 processes · safety and progress](Ports/Verification/UpstreamExamples/coverage.json#L2640-L2660) | 90,882 | 282,807 | Mutual exclusion and `DeadlockFreedom` held |

<details>
<summary>How did Swift, generated TLA+ and the upstream model compare?</summary>

For each [configuration](Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutexChecks.swift#L6-L16), the native Swift graph matched TLC’s graph for the generated TLA+, which in turn matched the [upstream model](https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/dijkstra-mutex/DijkstraMutex.tla). The checks compared reachable states, labeled transitions and selected outcomes.

The safety run selected no temporal property. The progress run excluded the noncritical step from its fairness requirement. Neither selected `StarvationFree`. The linked records identify the revisions checked for each population.

</details>

## Start with your own Swift code

You tap **Save**, keep typing and see **Saved** when an older write finishes. Is it safe to close the document?

[Try the Swift Testing walkthrough →](Documentation/GettingStarted.md) Let the checker find the failing order, replay the actions, fix the handler and keep a regression test.

| If you're interested in… | Start here |
|---|---|
| Trying SwiftUI | [Build a counter and a clock](Documentation/CounterAndClock.md) |
| Building an app | [Generated machines, SwiftUI, actors and effects](Documentation/GeneratedMachines.md) |
| Writing a model | [Actions, choices and control flow](Documentation/DSLDesign.md#independent-atomic-steps) |
| Diagnosing a failure | [Read a counterexample and replay public actions](Documentation/GeneratedMachines.md#understand-a-failure) |
| Connected devices | [Browse a Bluetooth peripheral](Examples/ApplePlatformExamples/README.md#browse-a-peripheral) · [Recover from a hub reset](Examples/ApplePlatformExamples/README.md#accessory-reset) |
| Algorithms | [Watch four sorts run](Examples/ApplePlatformExamples/README.md#watch-four-sorts-run) · [Step through Sorted Merge](Examples/ApplePlatformExamples/README.md#merge-two-sorted-lists) |
| Distributed systems | [Two-phase commit](Ports/Sources/UpstreamPorts/transaction_commit/TwoPhaseCommit.swift) · [Snapshot isolation](Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift) |
| Comparing Swift and TLC | [Initial states and labelled transitions](Documentation/FiniteGraphComparison.md) · [Temporal properties and symmetry](Documentation/TemporalSymmetryConformance.md) |

SwiftTLA is in development. See [installation instructions](Documentation/GettingStarted.md#try-it-in-swift) for the matching revision and [production readiness](Documentation/ProductionReadiness.md) for the scope of validation.
