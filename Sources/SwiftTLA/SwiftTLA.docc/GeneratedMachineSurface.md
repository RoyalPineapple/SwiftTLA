# Generated machine surface

`@TLAModel` compiles a Swift struct at build time and generates a nested
`Machine`. Its initialization, guards, and transitions execute ordinary Swift
without runtime specification compilation or interpretation. Declare independent
inputs with `@Action` and ordered turns with a `@Process` that awaits `@Step`
methods. The machine runs your own compiled methods.

## Generated types

Each generated machine exposes these `Sendable` value types:

- `State`: the authored Swift value with its declared fields.
- `Snapshot`: the complete execution state, including compiler-owned control.
- `Action`: a typed action identity and typed parameters.
- `Property`: a model-owned identity for each invariant, reachability goal, temporal property, and refinement.

The generated state keeps the authored collection types, including Swift
`Set`, `Array` and `Dictionary` and the modeled `ZeroBasedSequence`.
Set members and dictionary keys use formal identity. `ZeroBasedSequence` uses
contiguous offsets from zero. Pairs and records use generated immutable
structs, and finite unions use generated enums.
[Collection and indexing guide](../../../Documentation/ModelAuthoring.md)

A method `@Action mutating func advance()` with no arguments generates
`.advance`. A parameter such as `@In(1...4) request: Int` gives the checker
the payload domain. In application code, `send(.acknowledged(request: 1))`
selects one concrete action with its payload.
[Draft Save model](../../../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift)

## Direct generated-machine execution

`Machine.makeMachine()` selects the preferred start or requires a unique legal
start. Pass a typed `State` to `Machine.makeMachine(_:)` to select a legal start.

`send(_:)` applies one typed action. `isEnabled(_:)` reports whether one action
is permitted in the current state. Both methods can throw. `state` exposes the
current authored value. `snapshot` includes hidden control used during execution.

A process with a terminal step can expose the generated `.Terminating`
action. Include it in an exhaustive Swift switch when the generated enum has
that case. When the machine finishes, sending the terminal action leaves its
snapshot unchanged.

SwiftUI stores the generated machine directly in `@State`. A successful
`send(_:)` replaces the complete value with its next state.

## Generated actor

`Actor` is the library's ``MachineActor``, the same type for every model with an
input. It owns one machine, runs each input and the inside steps after it as one
unbroken run, and exposes the same typed state and actions. A model with outputs
needs a handler, which gets each output with the state after its step and an
inbox to send inputs back.

```swift
let actor = try await IndependentCounter.Machine.Actor()
try await actor.send(.advance)
let seeded = try await IndependentCounter.Machine.Actor(.init(value: 0))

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
