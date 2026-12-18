# ``SwiftTLA``

Define a typed state-transition model as a Swift struct annotated with
`@TLAModel`. The macro generates a Swift machine that runs your own methods.

## Overview

`SwiftTLA` contains generated-machine support, the checker and the compiler's
runtime pieces. `SwiftTLAMacros` contains `@TLAModel` and the authoring marks.
`SwiftTLATesting` contains `#check`.

Application code uses generated `State`, `Action`, machine, and
`Actor` types.

## Execute the generated machine

The generated machine runs the model's own compiled methods. It does not
compile the source model at runtime or use an expression interpreter.

```swift
var machine = try BoundedCounter.Machine.makeMachine()
try machine.send(.advance)
```

## Check the model

Check a model in a Swift Testing test and assert on its report.

```swift
@Test func holds() async throws {
    let report = try await #check(BoundedCounter.self)
    #expect(report.outcome == .held)
}
```

## Use the machine in an app

The generated machine is a Swift value. SwiftUI stores it in `@State`. The
generated `Actor` serializes access to the same machine.

Read <doc:GeneratedMachineSurface> for the generated API.

## Topics

### Generated machine

- ``GeneratedMachineError``
- <doc:GeneratedMachineSurface>
