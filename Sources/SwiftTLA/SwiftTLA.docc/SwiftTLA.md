# ``SwiftTLA``

Define a typed state-transition model as a Swift struct annotated with
`@TLAModel`. The compiler generates a Swift machine and a TLA+ export from
the same declaration.

## Overview

`SwiftTLA` contains the source language, compiler, generated-machine support,
and formal renderers. `SwiftTLAMacros` contains `@TLAModel`.

Application code uses generated `State`, `Action`, machine, and
`Actor` types.

## Execute the generated machine

The generated machine runs the transitions that the model declares. It does
not compile the source model at runtime or use an expression interpreter.

```swift
var machine = try BoundedCounter.Machine.makeMachine()
try machine.send(.advance)
```

## Check the generated machine

For a finite model, `checkReport` explores the generated transitions from the
current snapshot. Select properties using the model's `Property` cases.

```swift
let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
```

Read `report.coverage.stopReason` for why the search stopped and
`report.propertyResults[.truthfulBadge]?.observed` for the property verdict.
Use `ReachabilityGraph` when you need the retained states and edges.
[Draft Save client test](../../../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)

## Render the formal bundle

The generated export contains the TLA+ module and its configuration. It uses
the same model as the generated machine. A verification tool reads the model's
Swift source with `CompiledModel` from `SwiftTLACompiler`.

```swift
let counter = try CompiledModel(contentsOf: sourceURL, declarationNamed: "BoundedCounter")
let rendered = try counter.render()
let bundle = rendered.tlaBundle
let rootModule = bundle.root
let importedModules = bundle.imports
```

The bundle also contains imports, ownership, and provenance. Models on the
supported process export path can provide a PlusCal bundle.

```swift
let plusCal = try rendered.plusCalBundle()
```

## Use the machine in an app

The generated machine is a Swift value. SwiftUI stores it in `@State`. The
generated `Actor` serializes access to the same machine.

Read <doc:GeneratedMachineSurface> for the generated API. Read
`Documentation/FiniteGraphComparison.md` for exact bounded TLC comparison.

## Topics

### Compilation and bundles

- ``LoweredModule``
- ``CompilationIdentity``
- ``CompilationDiagnostic``
- ``TLAModuleBundle``

### Generated machine

- ``GeneratedMachineError``
- <doc:GeneratedMachineSurface>
