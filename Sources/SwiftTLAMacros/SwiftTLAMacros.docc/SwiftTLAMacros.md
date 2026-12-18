# ``SwiftTLAMacros``

Generate typed Swift state machines from model structs.

## Overview

Apply `@TLAModel` to a struct. Stored `var` properties supply model state.
Stored `let` properties without initial values supply configuration. The
compiler reads the struct's source and derives the generated `State`, `Action`,
`Machine`, and serialized `Actor` from the resolved model. The same resolved
model supplies the formal export.

## Authoring a model

Use `@Action` on a synchronous method for an independently enabled transition.
Use `@Process` on a `static async throws` method to describe ordered turns.
Mark each awaited turn `@Step`: a `private` synchronous instance method that
defines one atomic step. Only the process and its procedures await a step.
Execute the program through the generated machine. The machine calls your own
methods.

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Counter {
    var count = 0

    @Process("counter")
    private static func countOnce() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try require(count < 1)
        count += 1
    }

    @TLAName("Bounded") @Invariant
    var bounded: Bool { count <= 1 }
}

var counter = try Counter.Machine.makeMachine()
try counter.send(.advance)
```

A successful turn commits its writes and next position together. In a process
condition, a turn's Boolean result selects the continuation. A false
`require` throws and refuses that candidate. `Progress.pending` commits the
turn's writes and keeps its position. `Progress.completed` commits the writes
and follows the selected continuation. A process family declares a finite
population with one `@In` parameter and passes its member ID as the first
argument to each turn. Write process control with supported awaited conditions
and loops. Put state updates inside the turns.

A procedure is a result-free `async` instance method that awaits steps. It
needs no mark: the `@Process` function is the entry procedure. Await a
procedure right after a turn. The call ends that turn, and the procedure
returns to the next awaited turn. Await each procedure at one place. Pass it
the process ID, a parameter of the calling procedure or a literal. Supported
procedure parameters are `Int`, `Bool`, and `String`. The compiler owns the
procedure frame and process position. Use `@TLAName` to preserve a turn's formal label
and `@TLAModel(named:)` to preserve the formal module name.

## Compiler outcomes

`try CompiledModel(contentsOf: sourceURL, declarationNamed: "Counter")`, from
`SwiftTLACompiler`, compiles the authored struct for formal export. Choose a
configuration and validation scenario when rendering a configured model. Use
`Machine.makeMachine()` to evaluate generated initialization and construct
typed state. Compilation diagnostics identify unsupported source or a failed
compilation stage. When reporting a check, include the starts, limits, and
properties covered by that run.

## Topics

### Macros

- ``TLAModel(refinementTarget:named:effects:)``
- ``Action(_:)``
- ``Process(_:label:)``
- ``Step()``
