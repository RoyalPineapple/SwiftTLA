# Swift 6 isolation clients

Run the external package twice with Swift 6.2 or newer. Use separate build directories and the same SwiftTLA revision, dependency resolution, toolchain and flags. Run through the repository's authorized validation route. `SWIFTTLA_PACKAGE_PATH` can point a copied fixture at the exact candidate checkout.

| Environment | Selection | Expected result |
| --- | --- | --- |
| `SWIFTTLA_ISOLATION_MODE=nonisolated` | Test `IsolationClientTests` | An ordinary Swift 6 client checks the counter and sends `advance` from both entry points. |
| `SWIFTTLA_ISOLATION_MODE=main-actor` | Test `IsolationClientTests` | The same sources expand and compile with default MainActor isolation. The generic checker, detached client, typed send and full successor snapshot comparison still work. |
| `SWIFTTLA_ISOLATION_CONTROL=1 SWIFTTLA_ISOLATION_MODE=nonisolated` | Build target `IsolationControl` | Compiles. |
| `SWIFTTLA_ISOLATION_CONTROL=1 SWIFTTLA_ISOLATION_MODE=main-actor` | Build target `IsolationControl` | Rejects the call to `counter.advance()` in `advanceWithoutActor` as crossing MainActor isolation. `advanceOnMainActor` is legal. |

Run the controls from a disposable fixture copy to preserve the client lockfile. The control package has no SwiftTLA dependency. Its diagnostic must name the rejected call site. A failed product compile cannot serve as evidence that the default isolation setting was applied. A receipt should identify each actual compiler, target triple, SDK, deployment target and resolved dependency revisions. The manifest declares deployment floors for this fixture. It does not establish runtime availability on those OS releases or change SwiftTLA's supported toolchain.
