# Swift 6 isolation clients

This standalone package exercises the same SwiftTLA client under ordinary
nonisolated and default MainActor isolation. Its model target imports the
public `SwiftTLA` and `SwiftTLAMacros` products. Its tests import `IsolationClient`
and Swift Testing. [Package manifest](Package.swift)

## Run the retained tests

Use Swift 6.2 or newer in Swift 6 language mode. From this fixture, use the
repository's guarded `../../../scripts/local-validation.sh xcode-test IsolationClientTests`
with each `SWIFTTLA_ISOLATION_MODE` value below. The guard uses a fresh DerivedData
directory per invocation and targets macOS. A copied fixture can set
`SWIFTTLA_PACKAGE_PATH` to an exact candidate checkout. Keep the fixture directory
name `IsolationClients` when using the guard with a copy.

| Environment | Selection | Expected evidence |
| --- | --- | --- |
| `SWIFTTLA_ISOLATION_MODE=nonisolated` | Test target `IsolationClientTests` | Both counter entry points and the paired-delivery test pass. |
| `SWIFTTLA_ISOLATION_MODE=main-actor` | Test target `IsolationClientTests` | The same three tests pass with MainActor default isolation in both the client and tests targets. |
| `SWIFTTLA_ISOLATION_CONTROL=1 SWIFTTLA_ISOLATION_MODE=nonisolated` | Build target `IsolationControl` | Compiles. |
| `SWIFTTLA_ISOLATION_CONTROL=1 SWIFTTLA_ISOLATION_MODE=main-actor` | Build target `IsolationControl` | Rejects `counter.advance()` in `advanceWithoutActor` as crossing MainActor isolation. `advanceOnMainActor` is legal. |

The counter tests exercise the same `StateMachine`-generic check through a
MainActor caller and a detached task. Each checks that exploration reaches
`[0, 1, 2]`, the invariant holds, and `send(.advance)` produces the complete
checked successor snapshot. [Counter tests](Tests/IsolationClientTests/IsolationClientTests.swift)

Run the dependency-free control target from a disposable fixture copy to preserve
the client lockfile. Record the actual compiler, target triple, SDK, deployment
target, and dependency revisions for each client run. The fixture's declared
macOS 14 and iOS 17 floors describe its manifest. The macOS run supplies evidence
for its selected SDK and runtime. [Resolved dependencies](Package.resolved)

For distribution qualification, use copies of this fixture with `SWIFTTLA_PACKAGE_REVISION` set to the full published commit. The same manifest then resolves SwiftTLA through HTTPS. See [the remote Release checks](../../../Documentation/RemoteClientRehearsal.md#qualify-a-release-build).

## Migrate a payload delivery

The prior MeterAndLog fixture passed the case constructor to `Deliver`. The
legacy spelling is retained in the migration diagnostic controls.
[Migration controls](../../SwiftTLATests/Semantics/PairedSpecificationTests.swift)

```swift
Deliver(meter.effects.reading, to: log, as: Log.Action.record)
```

The standalone client uses the generated delivery reference. `Log` registers
its authored `Step` enum, and `Log.Action` is the generated alias for that type.
`Log.Step.Delivery.record` also names that declaration. [Client model](Sources/IsolationClient/MeterAndLog.swift)

```swift
Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
```

`try pair.send(.log(.record(value: 5)))` still sends a concrete action value.
The paired test first sends `.meter(.tick)`, which delivers readings `11` and
`12` in order. The receiver uses `store(state.last, value)` to retain the previous
reading. Both arguments are `Int`, so the test checks the actual pair `(11, 12)`
and then `(12, 5)` after the direct `send`. [Paired test](Tests/IsolationClientTests/MeterAndLogClientTests.swift)
