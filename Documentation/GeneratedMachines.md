# Generated machines

`@TLAModel` generates a typed Swift state machine. The machine owns its
execution state and exposes the declared fields through the model’s `State`
value. Sending a typed action runs your own method and updates the machine in
place.

```swift
var machine = try BoundedCounter.Machine.makeMachine()
try machine.send(.advance)
let state = machine.state
```

Application code uses the generated machine. Tests check it with
[`#check`](GettingStarted.md#check-a-model-in-a-test).

## Generate a machine

Import `SwiftTLA` and `SwiftTLAMacros`. Write a `@TLAModel` struct. Its
`private(set) var` properties describe state. Each method marked `@Action` or
`@Step` gives the generated machine an action.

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

    @Step private mutating func advance() throws {
        try #when(value < 1)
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
  starting at zero with `#when(value < 5)` can advance five times.
  See the [first counter](CounterAndClock.md#write-and-run-your-first-action).

A method marked `@Process` is a `private static async throws` function. Its body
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
`enqueueReadRequest` with `@Fair(.each) @TLAName("TryRead") @Action` to give
it another TLA+ name.

| Swift machine call | TLA+ action |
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
| `#check(Model.self)` | Every permitted start, as `initialMachines()` gives them. |

The [typed external client](../Tests/Fixtures/ExternalConsumerContracts/Sources/GeneratedTypedSurface/GeneratedTypedSurface.swift)
chooses value 2 by default, also accepts value 1, and rejects value 3. The [DraftSave configuration test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)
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
all four Boolean inputs.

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

The exercise uses `#oneOf` and `#when` for two possible successors. Public
`send` refuses that action when the destinations differ. Use `if` and `else if`
when the first matching branch has priority. The final `#when` in `refused`
reads the preceding write. When that check fails, the whole snapshot stays at
its starting value. The [exercise tests](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/OrderedUpdateLessonTests.swift)
send each action and compare the results.

### Text in state

A `String` field in authored state is stored in precomposed form (Unicode NFC).
Two strings that Swift treats as equal, such as "é" written as one character or
as "e" plus a combining accent, are therefore one machine state and one value in
the TLA+ export. Text read back from the machine is equal in Swift to the text
that went in, but its bytes can differ.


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
session then hands `.stopWriter(attempt:)` to the connected handler.
AVFoundation's callback sends `.writerFinished(attempt:)` with the original
writer's attempt ID. The machine selects whether to discard or keep the clip.
The file URL stays in the camera adapter. The Bluetooth example uses the same
pattern. [Apple example apps](../Examples/ApplePlatformExamples/README.md)

To deliver one model's outputs to another model's actions, hold both as members
of one model and wire them: see [Checking machines together](CheckingMachinesTogether.md).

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

## Check the model

Check a model in a test with `let report = try await #check(Model.self)` and
assert on the report. The check runs the same generated machine and calls the
same methods as `send(_:)`. [Getting started](GettingStarted.md#check-a-model-in-a-test)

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
| `#check(Model.self)` | Checks every claim of the model in a child process and returns a `CheckReport`. |
