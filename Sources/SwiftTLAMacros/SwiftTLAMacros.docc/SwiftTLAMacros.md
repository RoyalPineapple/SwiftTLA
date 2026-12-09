# ``SwiftTLAMacros``

Generate typed Swift machines from a `TLASpec` declaration.

## Overview

Apply ``TLAModel()`` to a source model declaration. The generated machine
includes an `Actor` type for serialized access.

During expansion, `@TLAModel` parses the supported builder syntax into typed
source declarations, compiles them, and derives the public machine surface from
that compilation. Generated initialization and transitions execute typed Swift
directly. The macro-parsed specification is authoritative for generated machines;
unsupported native constructs produce build-time diagnostics.

Swift-only enum metadata supplies generated Swift type names and source labels.
Transition and property meaning comes from compiled declarations.

## Supported authoring form

New application models use `#spec` and `Algorithm`. Declare persistent fields
in `State` and process-local state with the scope supplied by `Each`.
Use `Do` for each labeled atomic step.

```swift
@TLAModel
enum Counter {
    struct State {
        var count = 0
    }

    enum Action: String, CaseIterable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let counter = Algorithm {
                Do(Action.advance, when: state.count < 1) {
                    state.count += 1
                }
            }
            counter
        }
    }
}
```

`Var`, `Variable`, and `Action` are direct formal-declaration builders for
imported modules and parity fixtures. They are not an application authoring
style.

## Compiler outcomes

`try CompiledModel(contentsOf: sourceURL, declarationNamed: "Model")`, from
`SwiftTLANativeCompiler`, returns the compiled specification used by formal
rendering and bounded checking. The `spec` declaration is what the compiler reads
from source; its run-time value is not what the generated machine or the exported
TLA+ come from. `makeMachine()` evaluates generated initialization
and constructs typed state without compiling `Self.spec`. A `CompilationDiagnostic`
names a failed compilation stage and the next safe action.
Use bounded exploration before you make a broader behavior claim.

## Topics

### Macros

- ``TLAModel()``
