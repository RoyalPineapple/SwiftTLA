# Generated machine surface

`@TLAModel` makes a standalone Swift struct executable. Its initialization, guards, and transitions execute ordinary Swift
without runtime specification compilation or interpretation. Declare independent
inputs with `@Action` and ordered turns with a `@Process` that awaits `@Step`
methods. The machine runs your own compiled methods.

## Generated types

Generic code can use `ModelDefinition` for standalone models and `CheckableModel` for generic checking.

- Use the model value directly for both standalone and composed models.
- `Identity` includes control state and is the type of the subject’s `snapshot`.
- `Action`: a typed action identity and typed parameters.
- `Property`: a model-owned identity for each invariant, reachability goal, temporal property, and refinement.

The generated state keeps the authored collection types, including Swift
`Set`, `Array` and `Dictionary` and the modeled `ZeroBasedSequence`.
Set members and dictionary keys use formal identity. `ZeroBasedSequence` uses
contiguous offsets from zero. Records use generated immutable
structs, and finite unions use generated enums.
[Collection and indexing guide](../../../Documentation/ModelAuthoring.md)

A method `@Action mutating func advance()` with no arguments generates
`.advance`. A parameter such as `@In(1...4) request: Int` gives the checker
the payload domain. In application code, `send(.acknowledged(request: 1))`
selects one concrete action with its payload.
[Draft Save model](../../../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift)

## Run the model value

For a configured model, `try Home(configuredWith: settings)` prepares a legal start.
If the model has several starts, use `try Home(using: &rng)` to control the choice.
Supply both with `try Home(configuredWith: settings, using: &rng)`.
For a standalone model, `try Home(validating: value)` checks an explicit start.

A composed value retains its installed queues and pending replies across sends.
An actor's `model` and the value passed to a session handler retain the queues as
they were at that step. Copying that value lets you continue independently.

`send(_:)` applies a typed input and runs inside steps. `isEnabled(_:)` reports whether one action
is permitted in the current state. Both methods can throw. Read fields directly on the model. The checker includes hidden process control in state identity.

A process with a terminal step can expose the generated `.Terminating`
action. Include it in an exhaustive Swift switch when the generated enum has
that case. When the machine finishes, stepping the terminal action leaves its
snapshot unchanged.

SwiftUI can store the model directly in `@State`. A successful
`send(_:)` replaces the complete value with its next state.

## Generated actor

`Actor` is the library's ``MachineActor``, the same type for every model with an
input. It owns one machine, runs each input and the inside steps after it as one
unbroken run, and exposes the same typed state and actions. A model with outputs
needs a handler, which gets each output with the state after its step and an
inbox to send inputs back.

```swift
let actor = try await IndependentCounter.Actor()
try await actor.send(.advance)
let seeded = try await IndependentCounter.Actor(.init(value: 0))

let actorState = await actor.state
let seededState = await seeded.state
assert(actorState.value == 1)
assert(seededState.value == 0)
```

The typed initializer selects one unique state from the source model's declared
initial states. [Actor access client](../../../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/ActorAccess.swift)

## Ordered sequence expressions

In an action or helper, `values.reduce(seed) { result, item in … }` visits
elements from first to last. Use `values.foldRight(seed) { item, result in … }`
to visit from last to first. Both return the seed for an empty sequence.

## Checking

A test checks the model with `let report = try await #check(Model.self)` from
`SwiftTLATesting` and asserts on the report. The check explores the same
generated machine, which calls the same methods as `send(_:)`, from every legal
start. It runs in a child process, so a Swift trap in the model is a finding.
State constraints select states for exploration. They do not change
application transitions or action enabledness.
