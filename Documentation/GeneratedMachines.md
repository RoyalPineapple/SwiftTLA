# Generated machines

For a model without members, the struct you write is the executable value.
`@TLAModel` adds typed actions and the operations that drive them.
Sending an action runs your method and updates that value in place.

```swift
var machine = try IndependentCounter(configuredWith: .init())
try machine.send(.advance)
let value = machine.value
```

Application code uses the generated machine. See the [independent counter](CounterAndClock.md#write-and-run-your-first-action)
for the model above. Tests check it with [`#check`](GettingStarted.md#check-a-model-in-a-test).

## Generate a machine

Add the [SwiftTLAGate build plugin](GettingStarted.md#try-it-in-swift) to your model target.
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

    @TLAName("boundedCounter") @Process private static func count() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(value < 1)
        value += 1
    }
}
```

This process awaits one increment and finishes. A second `step(.advance)`
fails even with a higher limit because execution has already reached the end
of the process. The generated `.Terminating` action preserves the complete snapshot
after completion.

- **Run once.** Await the method once in a `@Process`.
- **Run whenever the guard holds.** Mark the method with `@Action`. A counter
  starting at zero with `#when(value < 5)` can advance five times.
  See the [first counter](CounterAndClock.md#write-and-run-your-first-action).

A method marked `@Process` is a private `async throws` function: `static` when it only
orders named steps, or a `mutating` instance method when it writes state between
its awaits. Its body runs the modeled turns in order. The compiler resolves each result's next
turn and both backends use that continuation. A direct call such as `try await BoundedCounter.count()`
stops the program, because no machine is running it. To take a specific
process turn use `step(_:)` on the model. The actor also runs
startup turns automatically. A process model runs on macOS 15, iOS 18 or later, and on Linux.

## State, actions, and transitions

- Read the application fields on the model, for example `machine.value`.
- `machine.snapshot` includes the execution control needed to distinguish states. Its type is the subject’s `Identity`.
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

Use `try machine.step(action)` to take one transition, nothing more. When a
`#oneOf` gives the step several outcomes, it takes one at random, as `send`
does. It returns `Void`. Read
the updated fields after success and save any fields you need before stepping.
`try machine.send(action)` accepts a public `@Action` input and then runs the
machine until it is idle. Use `step(_:)` to commit a particular internal turn
when inspecting execution. Sending an internal turn throws
`GeneratedMachineError.noMatchingSuccessor`. See [Use the machine in an app](#use-the-machine-in-an-app).
Use `try await actor.send(action)` for an actor-owned machine.

Distinctness is equality of complete snapshots. Pending effect requests, queued
messages, and process control can distinguish successors whose visible
fields agree. If two authored branches yield equal complete snapshots, a
step commits once. A connected session delivers the committed requests in
order. The checker visits both occurrences in order. A retained graph gives each its own transition slot, even when both lead to the same state.

| Result of evaluating the invocation | `step` |
| --- | --- |
| Zero successors | Throws `GeneratedMachineError.noMatchingSuccessor(reason:)`, with the reason the `#when` that said no gave (its condition, `count < 2 does not hold`, when it has no reason of its own), or what else stopped the step. When the runs of a `#oneOf` were refused for different reasons, each distinct reason appears once, sorted and joined by `; `. |
| One distinct successor | Commits that complete snapshot. |
| Several distinct successors | Commits one, picked at random as `randomElement()` picks a `#oneOf` value. The checker's own steps throw `GeneratedMachineError.ambiguousAction` instead. |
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

A computed `static var initial: Self` on the model supplies the preferred start
for `init(configuredWith:)`. When fields have explicit initial domains, the
default must identify one legal snapshot, including its hidden control state.
Validation constructs the legal starts in choice order before expanding the first
state. An empty choice domain skips that binding. An evaluation fault ends the
check at that binding, including when a previous binding produced a valid start.
No earlier start is expanded and no later binding is attempted.

| Entry point | Starts used |
| --- | --- |
| `Model(configuredWith: settings)` | Uses the preferred start when declared. Otherwise, chooses uniformly from the legal starts. For a model without settings, pass `.init()`. |
| `Model(using: &generator)` | Chooses a repeatable start with a seeded generator on a model without a preferred start. With settings, use `Model(configuredWith: settings, using: &generator)`. |
| `Model(validating: state)` | A legal complete start matching that typed state. An inadmissible state throws `invalidInitialState`. Multiple matches throw `ambiguousInitialState`. |
| `Model.initialMachines()` | The complete permitted starts for the selected configuration. The preferred start does not remove other starts. |
| `#check(Model.self)` | Every permitted start, as `initialMachines()` gives them. |

The [preferred level example](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/PreferredLevelStartTests.swift)
chooses level 1 by default, also accepts 0 and 2, and rejects level 3. The [DraftSave configuration test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)
starts both modes at the same public state, sends the same actions, and
observes a different badge. Use `Model(validating: state, configuredWith: settings)` when the model declares both.

### Migrating a handwritten `StateMachine`

Implement `visitOutcomes(for:resuming:_:)` in action order. With `nil`, visit every action.
With a selected action, visit its bindings only. Report `.attempt(action)` before
execution and `.step(...)` for each successful binding. Report a queue rejection
as `.capacityRejected(action)`. A visitor returning `false` ends delivery
immediately. Let visitor errors propagate. If an action expression fails, throw
`MachineActionEvaluationFailure(action:reason:)` at that binding. Stop before the
next binding. A refusal skips one candidate. A fault ends the check, even
after a successful occurrence. An interrupted expansion cannot establish
deadlock or exhaustion.

The `CheckingContext` argument and checking registers have been removed.
Move any history that changes a transition into the model snapshot. Supply
`static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)?`.
Return a predicate over the source, successor and the observations for that
occurrence, or return `nil` for an unconstrained machine. An unnamed predicate
still filters transitions. Declaring `actionConstraintNames` without a predicate
causes admission to throw `missingActionConstraintImplementation`.

If an invariant uses `atLevel`, declare `static var readsCheckingLevel: Bool { true }`
so the report identifies its traversal scope. Initial states have level 1.
Read `report.coverage.context.traversal?.dependsOnLevel` to check this qualification
before using a result as evidence of a complete invariant run.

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
in the model source through an ordinary Swift import. The client exercises
all four Boolean inputs.

**Example ID:** `generated-machine-direct-action`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DirectAction.swift`

```swift
// Example ID: generated-machine-direct-action

import SwiftTLA

func runDirectAction() throws {
    var machine = try BoundedCounter(configuredWith: .init())
    let actions = try machine.enabledActions()
    let transitionBefore = machine
    try machine.step(.advance)

    assert(actions == [.advance])
    assert(transitionBefore.value == 0)
    assert(machine.value == 1)
}
```

Use `isEnabled(_:)` to inspect available transitions. Handle errors from
`step(_:)`, such as changes since the last enabledness check.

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
    @State private var machine: IndependentCounter?
    @State private var diagnostic = ""

    var body: some View {
        VStack {
            Text("Value: \(machine.map { String($0.value) } ?? "-")")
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
                machine = try IndependentCounter(configuredWith: .init())
            } catch {
                diagnostic = String(describing: error)
            }
        }
    }

}
```

The view creates the independent counter with its throwing factory. It reads
generated state and sends its public `@Action` input. It stores each action error for display.

## Effects and presentation data

The generated machine owns state that controls which transition can occur.
Platform handles, received data, diagnostics, and animation are presentation
data.

In the camera, sending `.cancelRecording` commits the cancelling phase. The
session then hands `.stopWriter(attempt:)` to the connected handler.
AVFoundation's callback sends `.writerFinished(attempt:)` with the original
writer's attempt ID. The machine selects whether to discard or keep the clip.
The file URL stays in the camera adapter. The Bluetooth example uses the same
pattern. [Apple example apps](../Demo/Models/README.md)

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
3. On the new actor, call `machine.connect { output, state in ... }` with a
   handler made for that actor.

Hand over at a quiet moment: when no request waits for a reply. A reply is an
input sent to a session. Sent to the closed old session, it throws
`CancellationError`, and the new session does not get it.

## Use the machine in an app

Start the holder with its configuration and send inputs directly to it.

```swift
var machine = try Home(configuredWith: .init())
let outputs = try machine.send(.press)
```

`send` runs a public `@Action` input as one step. Then it runs the machine's inside steps
(process turns, and deliveries along wires) until none is enabled, and returns
the outputs that reached the top, in the order they were made. A model without
effects returns an empty array. The steps it took stay committed even if a later
inside step throws.

| What happens during `send` | Result |
| --- | --- |
| The input has no successor, for example because the wire it writes to is full | Throws `GeneratedMachineError.noMatchingSuccessor`; nothing changes. |
| The input or an inside step has a `#oneOf` with several values | Takes one at random, as `values.randomElement()` does; a value a later `#when` refuses is skipped. |
| Inside steps are still enabled after 100,000 of them, the guard in the `SystemScheduling` model | Throws `MachineRunError.stillRunning`; a `MachineActor` stops. |

`#check` makes sure the guard is never reached in a state it reached. For a
model with an input it checks the built-in claim "every input leads to idle":
after each input, and at the start, the inside steps stop, with every turn that
can run taking its turn, as the runtime's round robin does. A cycle of inside
steps fails it (`.neverIdle`, with the cycle in the trace), and so does a run
longer than the guard (`.runsPastGuard`). When it holds, the report gives the
longest run (`longestRun`). A model with no input has no `send` to hang, so a
process of it may run for ever. The guard stays for states the check did not
reach, so an app stops with a named error instead of hanging.

The check tried every value of each `#oneOf`, so the random pick is always a
step the check took. `#oneOf` is for choices nobody makes, such as which of
five stops a van drives to. An answer that comes from outside, such as whether
a payment was approved, is an input the app sends. For a run a test can
repeat, pass a seeded generator, as for Swift's `randomElement(using:)`:
`try machine.send(.drive, using: &generator)`. A `MachineActor` takes one too:
`MachineActor(machine: machine, using: generator) { output, state, inbox in … }`.
`step(_:)` and `runToCompletion(maximumSteps:)` pick the same way, and
`step(_:using:)` takes a generator too. The checker's own runs never pick, so
a check gives the same report every time.

The bound is `SystemScheduling.maximumInsideSteps()`. A process that loops
forever, such as the clock's `while true { try await tick() }`, never becomes
idle. Drive that clock one turn at a time with `step(.tick)`.

To react to each output as it happens, connect a handler:

```swift
let session = machine.connect { output, state in
    switch output {
    case .ring: bell.ring(volume: state.volume)
    }
}
try session.send(.press)
```

The session calls the handler right after the step that made each output, with
the machine's state at that moment, so the state can differ from the state at
the end of the run. The handler runs synchronously on the actor that connected
the session. `session.machine` is the machine after the last step.

A handler must not send to its own session while it runs: that send throws
`MachineRunError.sendInsideHandler` and changes nothing. To answer an output
with an input, record it in the handler and send it after `session.send`
returns. `session.close()` ends the session; every later send throws
`CancellationError`.

## Actor

Use `Home.Actor` to run `Home` on a `MachineActor`. It owns the whole composition. An input and the owned turns it enables
run together. Linked messages can still be queued when `send(_:)` returns.
Use `try await actor.settle()` to wait for linked work to run to quiet.
Services may still be in flight. The `async` initializer runs the startup turns of the
model's process before it returns. Its initializers take the same
configuration and typed initial state as the model’s initializers. A model with
outputs needs a handler, `{ output, state, inbox in }`, called on the actor
after the step that made each output; `inbox.send` sends an input back.

`send` refuses an input before any step, and changes nothing, when the model
does not take it now or when it is outside its `@In` domain
(`MachineActorError.outOfDomain`). A run that fails after a committed step
(the step budget) stops the actor: the steps
taken stand, and every later `send` throws `MachineActorError.stopped`. A
separate `await actor.state` reads the state when that call runs. Other
callers can send actions between the two calls. The counter below is the same
declaration used by the SwiftUI view.

**Example ID:** `generated-machine-actor`
**Fixture:** `Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/ActorAccess.swift`

```swift
// Example ID: generated-machine-actor

import SwiftTLA

func runActorAccess() async throws {
    let actor = try await IndependentCounter.Actor()
    try await actor.send(.advance)
    let seeded = try await IndependentCounter.Actor(.init(value: 0))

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
    var machine = try BoundedCounter(configuredWith: .init())
    let transitionBefore = machine
    try machine.step(.advance)
    let beforeFailure = machine

    assert(transitionBefore.value == 0)
    let isEnabled = try machine.isEnabled(.advance)
    assert(isEnabled == false)
    assert(machine.value == 1)

    var rejected = false
    do {
        try machine.step(.advance)
    } catch is GeneratedMachineError {
        rejected = true
    }
    assert(rejected)
    assert(machine == beforeFailure)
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
| `CheckableModel` | The type the checker explores. A standalone model is its own subject. A holder’s checked state includes its members and queues. |
| Generated `Action` | Represents declared actions and their typed parameters. |
| `snapshot` | Reads the subject’s complete current identity. |
| Generated `step(_:)` | Takes one transition: one typed action, or throws. A `#oneOf` with several values takes one at random. |
| Generated `send(_:)` | Takes one input, then runs the machine's inside steps until it is idle, and returns the outputs. |
| Generated `connect(_:)` | Connects a handler `{ output, state in … }` and returns a `MachineSession`. |
| Generated `isEnabled(_:)` | Tests whether one typed action is currently permitted. |
| Generated `Actor` | Serializes access to one generated machine. |
| Generated `enabledActions()` | Lists the typed actions enabled by the current state. |
| `#check(Model.self)` | Checks every claim of the model in a child process and returns a `CheckReport`. |
