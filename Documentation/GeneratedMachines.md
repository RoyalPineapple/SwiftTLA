# Generated machines

`@TLAModel` generates a typed Swift state machine from one resolved program.
The machine owns its execution state and exposes the declared fields through
the model’s `State` value. Sending a typed action updates the machine in place.

See [What a check establishes](CheckingEvidence.md) for the difference between
a property outcome, an expected outcome and the scope of a search.

```swift
var machine = try BoundedCounter.Machine.makeMachine()
try machine.send(.advance)
let state = machine.state
```

Application code uses the generated machine. Independent validation uses the
formal bundles from the generated export API.

## Generate a machine

Import `SwiftTLA` and `SwiftTLAMacros`. Write a `@TLAModel` struct. Its stored
variables describe state. Each method marked `@Action` or awaited from a
`@Process` gives the generated machine an action. The struct name becomes the
formal module name unless you supply `@TLAModel(named:)`.

**Example ID:** `generated-machine-bounded-model`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/BoundedCounter.swift`

```swift
// Example ID: generated-machine-bounded-model

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundedCounter {
    private(set) var value = 0

    @Process("boundedCounter") private static func count() async throws {
        try await advance()
    }

    private mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}
```

This process awaits one increment and finishes. A second send fails even
with a higher limit because execution has already reached the end of the
process. The generated `.Terminating` action preserves the complete snapshot
after completion.

- **Run once.** Await the method once in a `@Process`.
- **Run whenever the guard holds.** Mark the method with `@Action`. A counter
  starting at zero with `require(value < 5)` can advance five times.
  See the [first counter](CounterAndClock.md#write-and-run-your-first-action).

A method marked `@Process` is a `static async throws` function. Its body
awaits the modeled turns in order. The generated machine runs this function to
learn which turn comes next. A direct call such as `try await BoundedCounter.count()`
stops the program, because no machine is running it. Use the generated
`Machine`'s `send(_:)` instead. On a sequential machine that provides
`runToCompletion(maximumSteps:)`, you can use it to run uniquely enabled turns
to completion. A process model runs on macOS 15, iOS 18 or later, and on Linux.

## State, actions, and transitions

A caller uses three value types.

- The generated `State` contains the application fields. Reading `machine.state` returns their current values.
- `Snapshot` retains the complete execution state, including compiler-owned control state.
- `Action` contains declared actions and their typed parameters.

The method name determines the generated action case. Readers–Writers marks
`enqueueReadRequest` with `@Fair(.each) @TLAName("TryRead") @Action` to retain
the published TLC label.

| Swift machine call | TLC trace |
| --- | --- |
| `try machine.send(.enqueueReadRequest(actor: 1))` | `TryRead(1)` |

Authored collection fields keep the declared Swift type, including type
aliases. See [authored collection types](ModelAuthoring.md#authored-collection-types)
for collection spelling and key conversion. Tuples and structural records use
generated immutable structs. Named Swift records keep their declared types.
Both record forms expose typed fields. Finite unions become generated enums
containing exactly their declared values. These mappings apply recursively to
nested values.

Use `try machine.send(action)` to commit the only distinct successor of an
invocation. It returns `Void`. Read `machine.state` after success and save any
fields you need before sending. Use `try await actor.send(action)` for an
actor-owned machine.

Distinctness is equality of complete snapshots. Pending effect requests, queued
messages, and process control can distinguish successors with equal public
`State` values. If two authored branches yield equal complete snapshots, public
send commits once. A connected session delivers the committed requests in
order. The checker can retain both authored occurrences.

| Result of evaluating the invocation | Public send |
| --- | --- |
| Zero successors | Throws `GeneratedMachineError.noMatchingSuccessor`. |
| One distinct successor | Commits that complete snapshot. |
| Several distinct successors | Throws `GeneratedMachineError.ambiguousAction`. |
| An overflow, a missing dictionary key or a failed `precondition` | Stops the program with the ordinary Swift trap. |

A throw preserves the starting snapshot. `isEnabled(_:)` on a generated machine
can return `true` for several distinct successors.

Generated model expressions evaluate `ENABLED` only when expression evaluation reaches that operand.
A false guard or a satisfied alternative can skip the reference and its dependencies.
An evaluated reference uses the generated action relation, not a duplicate predicate that approximates its guard.
Evaluation errors propagate from required references.
These rules apply to action guards, state predicates, temporal predicates, and refinement mappings.
The compiler rejects cyclic enabledness dependencies.

`initialMachines()` returns every permitted initial machine. `successors(for:)`
returns every distinct successor machine for an action without changing the
receiver. A disabled action has an empty list. These values retain process
control, so each branch can continue independently. When a path already supplies
an exact destination, `successor(for:matching:)` returns the machine for that
snapshot if the action can reach it.

A computed `static var initial: State` on the model gives
`makeMachine()` its default. When fields have explicit initial domains, the
default must identify one legal snapshot, including its hidden control state.
Validation explores every legal start in those domains. Without a default,
`makeMachine()` requires a single legal snapshot.

| Entry point | Starts used |
| --- | --- |
| `Machine.makeMachine()` | The authored preferred start, or the unique legal start when there is no preference. |
| `Machine.makeMachine(state)` | A legal complete start matching that typed state. An inadmissible state throws `invalidInitialState`; multiple matches throw `ambiguousInitialState`. |
| `Machine.initialMachines()` | The complete permitted starts for the selected configuration. The preferred start does not remove other starts. |
| `machine.checkReport(…)` | The current complete snapshot, including transitions already taken. |
| `scenario.checkReport(…)` | The candidates supplied by that scenario. Read `startingSnapshots` and the report scope to see which starts the invocation used. |

The [typed external client](../Tests/Fixtures/ExternalConsumerContracts/Sources/GeneratedTypedSurface/GeneratedTypedSurface.swift)
chooses value 2 by default, also accepts value 1, and rejects value 3. It checks
from both configured starts and separately from a machine that has already
sent two actions. The [DraftSave configuration test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)
starts both modes at the same public state, sends the same actions, and
observes a different badge. Supply the intended configuration as well as a
typed start when the model declares both.

### Collection lookups and ordering

| Authored form | What the modeled operation does |
| --- | --- |
| `[Element]` sequence field | Uses Swift indices `0..<count`. The compiler converts the offset to a one-based TLA+ sequence index. An out-of-range lookup or replacement fails. |
| `ZeroBasedSequence<Element>` | Uses offsets `0..<count`. A value with a gap cannot be stored in this field. |
| `[Key: Value]` | Looks up domain keys, including sparse integer keys. A modeled read of an absent key fails. Use `updateValue(_:forKey:)` to add or replace a mapping and `removeValue(forKey:)` to remove it. |
| Dictionary literals and collection spelling | The compiler rejects duplicate literal keys in modeled function bindings. Use one spelling of a collection type throughout the model. |
| Sequence folds | `reduce` takes the accumulator first and visits elements from first to last. `foldRight` takes the element first and visits them from last to first. Use an explicit sequence when the order affects the result or the first failure. |

See [authored collection types](ModelAuthoring.md#authored-collection-types) and
[folding sequences](ModelAuthoring.md#folding-sequences) for examples. To reuse a
modeled helper across files, follow the external [shared-library client](../Tests/Fixtures/SharedLibraryClient/README.md).
It defines `AdmissionPolicy` in one library source and calls it from `PolicyGate`
in the model source. The plugin links the library once. The client exercises
all four Boolean inputs and inspects the named helper in the formal export.

**Example ID:** `generated-machine-direct-action`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DirectAction.swift`

```swift
// Example ID: generated-machine-direct-action

import SwiftTLA

func runDirectAction() throws {
    var machine = try BoundedCounter.Machine.makeMachine()
    let actions = try machine.enabledActions()
    let transitionBefore = machine.state
    try machine.send(.advance)

    assert(actions == [.advance])
    assert(transitionBefore.value == 0)
    assert(machine.state.value == 1)
}
```

Use `isEnabled(_:)` to advertise available actions. Handle errors from
`send(_:)`, including ambiguity and changes since the view checked availability.

A machine generated from one sequential algorithm also has
`runToCompletion(maximumSteps:)`. It takes the algorithm's one possible step
until the algorithm terminates, and returns the number of steps. Each step
reaches the state `send(_:)` reaches. A step with one outcome at most has one
generated body, which the model checker, `send(_:)` and the run all take; the
run calls it over the state held in local variables for the whole run, and a
collection it changes by one element changes in its own storage. Any other step
goes through `send(_:)`, which takes it only when it has exactly one outcome. It throws `RunToCompletionError` when more than one step is possible,
when no step is possible before the end, or when the step limit is reached. It
throws `CancellationError` when the current task is cancelled, and rethrows an
error that a step throws. After an error the machine holds the state after
its last completed step. A model with several processes, or without a control
location, has no such method.

### Work through a step

Start the [ordered-update exercise](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/OrderedUpdateLesson.swift)
at `(left: 1, right: 2)`. Copying right to left and then left to right yields
`(2, 2)` because the second operation reads the first write. For a swap, bind
either original value in a local `let` before writing that field. Both
`swapSavingLeft` and `swapSavingRight` yield `(2, 1)`.

The exercise uses `oneOf` and `require` for two possible successors. Public
`send` refuses that action when the destinations differ. Use `if` and `else if`
when the first matching branch has priority. The final `require` in `refused`
reads the preceding write. When that check fails, the whole snapshot stays at
its starting value. The [exercise tests](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/OrderedUpdateLessonTests.swift)
send each action and compare the results.

An independent action can write one field twice. Moving that body unchanged
into one `@Process` turn yields `plusCalRepeatedAssignment` at the
algorithm's validation scope. The diagnostic asks for a label between the
writes. Put the writes in separately awaited methods when the two control points are
intended. If the operation must stay atomic, compute the result before its
single write and preserve the original checks and evaluation order. The
[PlusCal control test](../Tests/SwiftTLATests/Backends/PlusCal/PlusCalTranslatorRuleTests.swift)
checks the diagnostic and compiles the split form.

### Text in state

A `String` field in authored state is stored in precomposed form (Unicode NFC).
Two strings that Swift treats as equal, such as "é" written as one character or
as "e" plus a combining accent, are therefore one machine state and one value in
the TLA+ export. Text read back from the machine is equal in Swift to the text
that went in, but its bytes can differ.

### Browse the Draft Save surface

The [authored model](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift)
defines the action and request payloads. The [external interface test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)
uses the corresponding generated types, sends an effectful save through a
connected session, and sends an edit through the generated actor.

| To do this | Use this typed entry point |
| --- | --- |
| Choose acknowledgment semantics and start | `DraftSave.Configuration(acknowledgeEveryEdit:)` and `DraftSave.Machine.makeMachine(configuration:)` or `makeMachine(_:configuration:)` with a `DraftSave.State`. |
| Read a committed result | `machine.state` for visible fields or `machine.snapshot` for complete execution state. |
| Apply an editor event | `send(_:)` takes `DraftSave.Action`, including `.edit`, `.save`, `.acknowledged(request: Int)` and `.retire(request: Int)`. |
| Deliver a save | `machine.connect` creates an actor-bound session. Its receiver accepts `DraftSaveRequest.write(request: Int, revision: Int)`. |
| Check the badge | `machine.checkReport` takes the generated `.truthfulBadge` property. A safety witness can use `replay(from:)` to send its recorded actions. |
| Share ownership across tasks | `DraftSave.Machine.Actor` serializes operations on its machine. Read `await actor.state` when you need the actor's current state. |

Follow the [effect and acknowledgment](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSaveClient.swift)
through the client, the [bounded native check](DraftSaveWalkthrough.md) through
the walkthrough, and the same [view](../Examples/DraftSaveiOS/Sources/DraftSaveDemoApp.swift)
through the standalone iOS rehearsal. The [collection table](#collection-lookups-and-ordering)
covers the same generated `State` contract when models include collections.

## SwiftUI

The generated machine is SwiftUI state. Keep it directly in `@State`,
read its typed state, and send typed actions. A successful action replaces the
complete state in one transition.

**Example ID:** `generated-machine-swiftui`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/CounterView.swift`

```swift
// Example ID: generated-machine-swiftui

import SwiftTLA
import SwiftUI

struct CounterView: View {
    @State private var machine: BoundedCounter.Machine?
    @State private var diagnostic = ""

    var body: some View {
        VStack {
            Text("Value: \(machine.map { String($0.state.value) } ?? "-")")
            Button("Advance") {
                do {
                    guard var machine else { return }
                    try machine.send(.advance)
                    self.machine = machine
                    diagnostic = ""
                } catch {
                    diagnostic = String(describing: error)
                }
            }
            if diagnostic.isEmpty == false {
                Text(diagnostic)
            }
        }
        .task {
            guard machine == nil else { return }
            do {
                machine = try BoundedCounter.Machine.makeMachine()
            } catch {
                diagnostic = String(describing: error)
            }
        }
    }

}
```

The view creates the machine with its throwing factory. It reads generated
state and sends generated actions. It stores each action error for display.

## Effects and presentation data

The generated machine owns state that controls which transition can occur.
Platform handles, received data, diagnostics, and animation are presentation
data.

In the camera, sending `.cancelRecording` commits the cancelling phase. The
session then delivers `stopWriter(attempt:)` to the connected receiver.
AVFoundation's callback sends `.writerFinished(attempt:)` with the original
writer's attempt ID. The machine selects whether to discard or keep the clip.
The file URL stays in the camera adapter. The Bluetooth example uses the same
pattern with an enum receiver. [Apple example apps](../Examples/ApplePlatformExamples/README.md)

### Send to a pair with a typed wire

In `MeterAndLog`, a tick issues readings 11 and 12. The pair names
`Log.Action.Delivery.record` as the receiving declaration for the meter's
effect.

```swift
@PairBuilder
static func pair(meter: MachineInPair<Meter>, log: MachineInPair<Log>, link: PairLink) -> [any PairComponent] {
    Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
}
```

The reference uses the declared action and the formal name from
`@Action`. In the identity control, `record(value:)` and `discard(value:)`
both take an `Int` and describe themselves as `DiscardReading(value: 0)`.
The wire still selects `record`, whose formal name is `StoreReading`. Choosing
`Log.Action.Delivery.discard` selects a different action with the same
payload signature. [Identity control](../Tests/SwiftTLATests/Semantics/PairedSpecificationTests.swift)

Application code sends concrete actions to the generated pair.

```swift
var pair = try MeterAndLog.Machine.makeMachine()
try pair.send(.meter(.tick))              // previous = 11, last = 12
try pair.send(.log(.record(value: 5)))    // previous = 12, last = 5
```

A successful paired `Machine.send` settles both wired queues before returning.
`isEnabled(_:)` only tests the participant's first step. A later delivery can
still refuse the transaction. If that happens, the complete pair snapshot is
unchanged. A connected session releases unwired
requests to the application receivers only after all deliveries succeed.
Checking and replay via `Interleaving` can observe each queued delivery as a
separate step. [Paired dispatch tests](../Tests/SwiftTLATests/Checker/PairedMachineCheckingTests.swift)

The wire checks payload types in their declared order. The receiver writes
`previous = last` before `last = value`. The client checks both fields
after a wire delivery and after sending an action directly. The readings
differ, so reversing those writes would fail the assertions. [Standalone model](../Tests/Fixtures/IsolationClients/Sources/IsolationClient/MeterAndLog.swift) · [Client assertions](../Tests/Fixtures/IsolationClients/Tests/IsolationClientTests/MeterAndLogClientTests.swift)

For an existing wire with a payload, change `as: Log.Action.record` to
`as: Log.Action.Delivery.record`. A `String`-backed action with no payload
uses `as: .name`. Application sends continue to use action values such
as `.log(.record(value: 5))`.

### A session stays on its actor

`connect` makes a session on the actor that calls it. Steps run there, and
requests are delivered there. The session is not `Sendable`: it cannot move to
another actor, and code with no actor cannot connect one.

To continue on another actor, hand over the machine, not the session:

1. Call `session.close()` on the old actor. After that, every send to the old
   session throws `CancellationError` and changes nothing.
2. Read `session.machine` there. It is a `Sendable` value, and it stays
   readable after `close()`.
3. On the new actor, call `machine.connect { send in ... }` with a receiver made
   for that actor. A receiver belongs to one session; do not share it.

Hand over at a quiet moment: when no request waits for a reply. A late reply is
addressed to the old session. If the old session is closed or released, the
reply closure throws `CancellationError`, and the new session does not get the
reply. If the old session is alive and not closed, the reply changes the old
machine, and the new session does not see it.

## Actor

`Actor` owns one generated machine. Actor isolation serializes `send(_:)`,
and it exposes the same generated `State` and `Action`
values. A separate `await actor.state` reads the state when that call runs.
Other callers can send actions between the two calls. Its initializer accepts
the same typed initial state as `makeMachine(_:)`. The counter below is the
same declaration used by the SwiftUI view.

**Example ID:** `generated-machine-actor`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/ActorAccess.swift`

```swift
// Example ID: generated-machine-actor

import SwiftTLA

func runActorAccess() async throws {
    let actor = try BoundedCounter.Machine.Actor()
    try await actor.send(.advance)
    let seeded = try BoundedCounter.Machine.Actor(.init(value: 0))

    let actorState = await actor.state
    let seededState = await seeded.state
    assert(actorState.value == 1)
    assert(seededState.value == 0)
}
```

## Validate the generated API

Validate the state before and after a transition. Also validate the enabled
condition and a rejected action. These tests exercise the generated Swift API.

**Example ID:** `generated-machine-testing`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/GeneratedMachineTests.swift`

```swift
// Example ID: generated-machine-testing

import SwiftTLA

func runGeneratedMachineTesting() throws {
    var machine = try BoundedCounter.Machine.makeMachine()
    let transitionBefore = machine.state
    try machine.send(.advance)
    let beforeFailure = machine.state

    assert(transitionBefore.value == 0)
    let isEnabled = try machine.isEnabled(.advance)
    assert(isEnabled == false)
    assert(machine.state.value == 1)

    var rejected = false
    do {
        try machine.send(.advance)
    } catch is GeneratedMachineError {
        rejected = true
    }
    assert(rejected)
    assert(machine.state == beforeFailure)
}
```

## Native exploration

Generated models conform to `StateMachine`. `successors()` enumerates every
action and successor using the same functions that `send(_:)` calls.
`MachineValidator.run(initialMachines:maximumStates:checking:stopOnViolation:emit:)`
checks those successors without retaining a complete graph. Its typed events
let a caller consume states, labeled edges, and decisive failures as they occur.
Only an `exhausted` summary establishes complete exploration; an early
counterexample has a valid verdict but only a partial graph. This checker needs
neither TLC nor the parity harness.

`scenario.simulate(maximumDepth:using:)` samples one configured generated-machine
behavior with a caller-supplied random generator. `maximumDepth` counts transitions
after the initial state, matching TLC's `-depth`. It
checks selected invariants on every generated successor of the sampled action,
even when a complete state repeats. It checks selected temporal properties on
the sampled trace graph, evaluating fairness enabledness from generated
transitions rather than only the sampled edges. A violation includes a typed
witness. Reaching the depth limit or an unchecked dead end without a violation
is inconclusive, never proof of a property or graph completion. The simulator
rejects checks it cannot establish.

`ReachabilityGraph(initialMachines: Model.initialMachines(), maximumStates: limit)`
explores those native successors with `MachineValidator`, the one exhaustive
search, and keeps the graph its events describe. It does not compile or interpret
expressions and does not invoke TLC. Supply initial machines from one finite configuration.

The graph retains all initial snapshots and labeled transitions. Snapshot identity
includes control state: two equal public `State` values can still have different
successors. Exploration throws on exhaustion of the state limit or cancellation;
it never returns a truncated graph as complete. Exploration evaluates generated
assumptions and invariant predicates. It retains invariant and deadlock failures in `safetyViolations` while completing the graph;
Deadlock reporting is enabled by default; normal algorithm termination is
not a deadlock. `trace(to:)` finds a
shortest native execution by breadth-first search in discovery order, so it ends with the
edge that first discovered the target. False assumptions and
evaluation errors throw. Temporal checking and independent equivalence validation
remain separate; empty safety results do not establish liveness or equivalence.

For a worked example, see [diagnose a midnight rollover](#diagnose-a-midnight-rollover).
Use the generated `Machine.Expect` to name an interaction and supply its action,
starting state, and expected result. The clock declares
`ClockModel.Machine.Expect("midnightRollover", sending: .tick, from: startingState, toProduce: midnightState)`.
Use `toFailWith: .noMatchingSuccessor` to expect a rejection. Pass the
interaction in the `expectations:` array of `Machine.ValidationScenario.run`.
Each selected expectation initializes its own machine with the scenario
configuration and calls public `send` once. An invalid start is reported
separately. Rejection compares the complete execution snapshot, including
control. Read `report.publicActions` beside the exploration outcome, or call
`scenario.checkPublicActions()` to exercise only the interactions.

For a successful send or `.noMatchingSuccessor`, `compiledModel.render(validation: scenario).publicActionChecks` exposes a companion TLA+ module and CFG per selected expectation. Each checks the configured model’s initial state and named action in a one-step run. The ordinary exploration keeps its own check selections. Export reports unsupported evaluation errors, ambiguous-action expectations, and initializers with formal failure predicates. Full-width Swift overflow needs an integer representation the pinned TLC can evaluate. Use `checkPublicActions()` for the native result in those cases.

### Check the exact result of a send

`Machine.Expect` can check the amount of a withdrawal. From a balance of 20,
a request to withdraw 10 should produce a balance of 10. An implementation that
subtracts 9 can satisfy a `nonNegativeBalance` invariant and still fail that
interaction. The example uses the same typed call and expected state with
both implementations. `checkPublicActions()` checks the named start and
argument. The selected exploration reports the balance invariant separately.
An action constraint filters the checker’s admitted transitions. Public send
uses the generated action behavior before that filtering.
[Withdrawal model](../Tests/SwiftTLATests/Semantics/WithdrawalActionExpectationFixtures.swift) ·
[Native and configured TLC tests](../Tests/SwiftTLATests/Semantics/WithdrawalActionExpectationTests.swift)

### Understand a failure

Print `machine.checkReport(properties:checkDeadlock:maximumStates:)` to inspect one
search. Use `report.coverage` for programmatic checks. Its `stopReason` explains
why the search ended. Read each property's `observed` and `expected` values
separately. An expected violation can produce `.metWithinScope` while the property
itself was violated. Check `searchIdentity` before interpreting an exhausted
VIEW search. The report previews three starts and retains all typed candidates
in `startingSnapshots`.

On a safety counterexample, step zero is the initial snapshot. Each subsequent
step carries the actual action, including its arguments, and the complete
destination snapshot. The report numbers the snapshots that appear in its paths.
Two identical public field descriptions can have different numbers if control
state differs. A return to the same snapshot reuses its number.

Use `witness.transitions` to inspect each recorded move. Each element gives
you the complete `before` and `after` snapshots, the optional action and any
recorded branch evidence. Its `id` is the arrival index in this witness,
starting at 1. An initial violation has no transitions. Read its snapshot from
`witness.transitions.initialSnapshot`. A checking path can include a move that
public dispatch cannot replay.

Use `witness.invariantLocation(for:)` to locate the violated invariant and
`witness.branch(at:)` to locate the recorded authored branch when available. These
are build-time source ranges with UTF-8 byte columns. Shared reports display
the portable `fileID`. A local tool can use the separate `file` property to
open the source revision that produced the machine. Moving a declaration can
change its coordinates without changing the formal model.

A selected `Reachable` goal reports a path, including a match at a constraint boundary, or reports unreachable after exhaustion. An early stop can leave a goal undetermined. Use `scenario.checkReport(maximumStates:)` for configured temporal properties. On exhaustion the report lists the effective fairness scopes. A temporal counterexample shows the prefix and repeating cycle, including implicit stuttering.

Use `machine.check(properties:checkDeadlock:maximumStates:)` to explore from the
machine's current snapshot, including its control state. To explore from several
starts together, pass them to `ReachabilityGraph.check(initialMachines:maximumStates:checking:)`.
If the model already declares
a safety scenario, `scenario.check(maximumStates:)` uses that scenario's
initial machines, selected checks and VIEW. With a VIEW, states with the same view
value are one state; the graph keeps the first complete state found for each.

`start.replay(witness)` returns the generated machine at the last recorded
snapshot. Step zero checks the starting snapshot and configuration. Each later
step selects the successor matching the recorded action and complete destination.
A mismatch throws `ExplorationError.replayMismatch(step:)` with the first
differing index. Errors evaluating an action propagate. This establishes that
the generated machine can follow the recorded path. The original check supplies
the property verdict.

For a generated `Machine` with actions, start at the recorded configuration
and complete initial snapshot. `try witness.replay(from: start)` calls the
machine's public `send` for each action and checks the configuration and
complete snapshot after each step. A matching result reports
`dispatch == .publicSend`. If dispatch finds distinct successors, replay
reports the first ambiguous step even when a graph path exists.

`replay(from:sending:)` runs a supplied callback and reports
`dispatch == .callerSupplied` when the snapshots and configuration match.
For a pair, public replay on `Interleaving` sends the recorded delivery actions
individually. The application's paired `Machine.send` settles deliveries as
part of its own call.

Search-dependent checks can use information from outside the reported path.
For example, global freeze restricts future moves on every branch once the
search first finds a solution for a selected component. Replaying a path can
confirm its generated moves. Checking that a candidate path obeys global freeze
requires reproducing the configured search, including discoveries on other
branches. [Global-freeze replay test](../Tests/SwiftTLAParityTests/DieHardestCorpusCheckingTests.swift)

The replay result's `yields(at:)` describes what the checker observed. Equal
destinations can have distinct authored origins even though public dispatch
commits once. Consult `hasCompleteYieldEvidence(at:)` before counting them.
A check can stop at the first violating candidate before all arms have run.

| What happened? | What can the caller conclude? |
|---|---|
| Sending an action found zero successors | The action was disabled at this snapshot. The machine kept its previous state. |
| Sending an action found several distinct successors | Public send could not choose a destination. Use the complete destination from the witness for recorded-path replay. |
| Evaluating an action threw a model error | Report the operation and its available error detail. A partial assignment inside the action is not a committed transition. |
| A selected invariant failed | The witness includes a reached snapshot that violates that property. An initial violation can have zero actions. |
| The search exhausted its frontier | The safety check covered the reachable graph for its supplied starts, configuration, constraints and selection. |
| Exploration threw `stateLimitExceeded` | The state budget stopped the search. A passing verdict for the unexplored states is unavailable. |
| Simulation ended without a violation | Report the sampled scope and the stop reason. Other choices may lead to other outcomes. |

When presenting a result, keep the start, selected checks, bounds and
completion reason alongside it. Keep any captured failure history in order.
A first-error report or an early witness cannot tell you how many later
branches would fail.

The [Draft Save walkthrough](DraftSaveWalkthrough.md) shows a delayed
callback discovered by native checking and reproduced through public send.
It uses `coverage.oneLineSummary` for the observation and stopping reason.
The [adoption guide](Adoption.md) covers a shadow pilot and support records.

For independent validation, `machine.formalProjection(of: snapshot)` converts the
complete native snapshot to a validated `TLAStateProjection`. The macro emits
this conversion from resolved types, including compiler-owned control state.
Collection members use the machine's configured correspondence to formal IDs;
unknown members and malformed formal values throw. Use one finite configuration
for the entire graph. This explicit serialization boundary does not invoke TLC.

### Diagnose a midnight rollover

The `midnight` validation in `BrokenMidnightReport` starts at 23:59:59, checks
`validTime` and `midnightRollover`, and leaves deadlock checking off. The tick
resets minutes and seconds and leaves the hour at 23. With a three-state limit,
full-snapshot exploration exhausts after two states and one transition.
`validTime` is satisfied, the expectation fails, and the selection summary is
`.failed`. With a one-state limit the range verdict is undetermined and the
same interaction still fails. Read these outcomes separately in `report.coverage`.
[Broken clock fixture](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/NativeReportFixtures.swift) ·
[External report test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/NativeCoverageClientTests.swift)

To reproduce the bug in the app's `ClockModel`, change the midnight assignment
from `hour = hour == 23 ? 0 : hour + 1` to `hour = hour == 23 ? 23 : hour + 1`. Use the same public send as the
SwiftUI Tick button. `checkPublicActions()` runs only the named interaction
from its declared 23:59:59 start. The separate report below selects `validTime`
from one current snapshot, with deadlock checking off and a ten-state limit.
[Clock model](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift) ·
[Clock view](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockView.swift)

```swift
let start = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
var clock = start
try clock.send(.tick)
print(clock.state)
for result in try ClockChecks.clockCorrectness.checkPublicActions() {
    print(result.name, result.verdict)
}

let report = try start.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 10)
print(report)
if case .counterexample(let witness) = report.outcome {
    let replay = try witness.replay(from: start)
    print(replay.machine.state)
}
```

With the hour left at 23, the send produces 23:00:00 and
`midnightRollover` fails. Changing the assignment to `hour += 1`
produces 24:00:00. That variant yields a one-tick safety counterexample.
Use `witness.invariantLocation(for: .validTime)` to locate the failed
declaration. The external
hour-range test exercises a one-tick violation and checks the invariant source
location, exact start and complete replayed snapshot.
[External counterexample and replay test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/GeneratedMachineDocumentationTests.swift)

Restore `hour = hour == 23 ? 0 : hour + 1` and repeat from 23:59:59. The send produces 00:00:00
and `midnightRollover` passes. Both the 23:00:00 and 00:00:00 versions keep
ticking, so their ten-state reports leave the range verdict undetermined for
this start. The standalone Swift
regression pins that start, sends one tick and checks the complete midnight
snapshot and the invariant on arrival.
[Midnight rollover regression](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/ClockRolloverRegressionTests.swift)

## Export formal artifacts

In a verification tool, pass the model’s Swift source file to the compiler.

```swift
import SwiftTLACompiler

let counter = try CompiledModel(contentsOf: sourceURL, declarationNamed: "BoundedCounter")
let bundle = try counter.render().tlaBundle
```

The macro and the compiler client share the declaration parser and type resolver.
Pass a generated configuration to `counter.render(configuration:)` to bind parameters.
Pass a validation scenario to `counter.render(validation:)` to export its selected checks
and public-action expectations. For a generated refinement, supply the referenced
model declarations in `linking:`.

Generated machines execute native Swift initialization, guards, updates, and property checks.
Construction and transitions do not compile the specification or interpret formal values.
Unsupported export operations produce a diagnostic rather than an interpreter fallback.
The formal-core compilation API remains for explicit compiler and imported-module boundaries,
not as the application export route.

The model's struct declaration supplies the state, configuration, actions or
process turns, and checking properties. Unsupported native operations produce
build-time diagnostics.

`violatedInvariants(atLevel:)` returns typed `Property` values for false invariants in the current state.
The behavior length is 1 at the initial state and increases by one per transition.
`assumptionsHold()` evaluates the declared assumptions. These checks do not remove
invariant violations from the transition relation.

State constraints select states for exploration. They do not disable application
transitions or resolve an ambiguous action. Exploration retains invariant witnesses
outside the constraint, even though those states are absent from its transition graph.

## Evaluate a module without states

A model with only configuration inputs and `@Assumption` predicates has no
machine graph. A typed `ValidationScenario` supplies the configuration. Call
`evaluateAssumptions()` to run it, or use the source compiler for its formal artifact.

`evaluateAssumptions()` returns an `AssumptionEvaluation`. Its `satisfied` value
reports the assumption result. Its `evaluatedValues` array contains each value
recorded by `printValue(_:)` in evaluation order. A reached call records its
operand and returns true for the predicate. The Stones model uses it in both
a solution branch and a fallback branch. Its typed recursive helper computes
candidate partitions for the configured puzzle.
[Stones model and configurations](../Ports/Sources/UpstreamPorts/Stones/Stones.swift)

## API reference

| Name | Role |
| --- | --- |
| `@TLAModel` | Generates the typed machine surface for a source model. |
| `GeneratedMachineError` | Reports a rejected or invalid generated-machine operation. |
| Generated `State` | Holds declared model variables as Swift values. |
| Generated `Action` | Represents declared actions and their typed parameters. |
| Generated `state` | Reads the complete current generated state. |
| Generated `send(_:)` | Applies one typed action or throws. |
| Generated `runToCompletion(maximumSteps:)` | Runs one sequential algorithm to its end, one step at a time, each step reaching the state `send(_:)` reaches. |
| `RunToCompletionError` | Reports why a run stopped before the algorithm's end. |
| Generated `isEnabled(_:)` | Tests whether one typed action is currently permitted. |
| Generated `Actor` | Serializes access to one generated machine. |
| Generated `enabledActions()` | Lists the typed actions enabled by the current state. |
| Generated `Machine.ValidationScenario.run` | Builds a named validation from its typed configuration and check selections. |
| Scenario `evaluateAssumptions()` | Returns the verdict and evaluated `PrintT` values for a state-free module. |
| Compiler `render(validation:)` | Exports TLA+ and configuration from the same model. |
