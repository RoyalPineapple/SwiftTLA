# ``SwiftTLAMacros``

Generate typed Swift state machines from model structs.

## Overview

Apply `@TLAModel` to a struct. `private(set) var` properties hold model state.
`let` properties without a value are configuration inputs, given whenever a
machine or a check is made. The macro adds typed actions and an `Actor` for driving the model.
Both use your compiled methods.

## Authoring a model

A model has three kinds of method.

- An `@Action` method is an input: the application sends it, and the checker
  tries it in every state.
- A `@Step` method is a `private` synchronous method that only a `@Process` of the
  model awaits. A process is a `private async throws` function, `static` when it
  only orders steps or `mutating` when it writes state itself; each `await` of a
  step is one atomic turn.
- A method with no mark is a helper. It runs inside the step or claim that
  calls it.

Inside a step, `try #when(condition)` refuses the step when the condition is
false, and `let value = try #oneOf(values)` tries each value. `#anyOf(values)`
on a stored property gives its starting values, and `#choose(from:) { test }`
picks one fixed member. Outputs are the cases of the `@Outputs` enum nested in the model. Claims are
computed properties: `@Invariant`, `@Reachable`, `@Eventually`, `@Temporal` and the others,
each named by its property. `@TLAName` gives a declaration another TLA+ name.

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Counter {
    private(set) var count = 0

    @Process private static func countOnce() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(count < 1)
        count += 1
    }

    @Invariant var bounded: Bool { count <= 1 }
}

var counter = try Counter(configuredWith: .init())
try counter.send(.advance)
```

A process family declares a finite population with one `@In` parameter and
passes its member ID as the first argument to each step. A model may also hold
other models as members, each marked `@Owned` or `@Linked`, and take each member's outputs in an `@Outputs(of:)` method.

Check a model in a Swift Testing test with `#check` from `SwiftTLATesting`.

## Topics

### Models and methods

- ``TLAModel(refinementTarget:)``
- ``Action()``
- ``Process()``
- ``Step()``
- ``Outputs()``
- ``TLAName(_:)``

### Inside a step

- ``when(_:)``
- ``oneOf(_:)``
- ``anyOf(_:)``
- ``choose(from:_:)``
- ``In(_:)``

### Members

- ``Owned()``
- ``Linked(capacity:)``
- ``Outputs(of:)``

### Fairness

- ``Fair()``
- ``Unfair()``
- ``Fairness()``

### Claims

- ``Invariant()``
- ``Reachable()``
- ``Eventually()``
- ``AlwaysEventually()``
- ``EventuallyAlways()``
- ``LeadsTo(from:)``
- ``Temporal()``
- ``Assumption()``
- ``Constraint()``
- ``ActionConstraint()``
- ``StateView()``
- ``Symmetry()``
- ``Refinement(behavior:)``
