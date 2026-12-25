# Handoff: the author's struct is the state

**Goal.** The author's `@TLAModel` struct is the only state type. Storing, comparing, hashing, traces and TLA+ export read the struct. No generated second type (`Machine.State`, `Snapshot`) and no conversion to one. This must hold before the new runtime and checker replace the old ones on main.

## Where it is
- Branch `claude/struct-names`, head `9dec3f55`. It sits on the shapes line `a8716617` (`claude/struct-owned-shapes` merged into the shared composition line).
  - `306573d4`: names linked-holder process steps and member turns by their actions.
  - `5049d7b0`: generated `_systemFormalLabels` returns `[SwiftTLA.TLAValue.StringLiteralType]`, not `[Swift.String]`.
  - `9dec3f55`: `Tests/SwiftTLATests/Links/NewPathReadsTheStructTests.swift` (CI scan, see below).
- Already on the shared line:
  - `e8008823`: single models and holders key and export from the struct (library `Runtime/Links/HeldFields.swift`: `_HeldFields`, `_HeldKey`, `_heldFormal`, `_heldOutputs`).
  - `9a968bd4`: owned holders key and export from the struct.
  - `53b77276`: TLC step names.

## Tested, and how
- Strict TLC shape comparison (`Tests/CompositionShapeTests/StrictShapeComparisonTests.swift` against `Tests/Fixtures/CompositionShapes/*.graph`): 127 of 195 strict at `a8716617` (82 before), nothing lost.
- `306573d4` targets the 12 shapes that differed only by step label (T/WL/WO_O1 PLN/PON, WO_O1 PNS/POS/PLS/PNA/POA/PLA). **Not run yet.**
- `NestedOwnedKeyTests` (nested owned members keep distinct keys): written, not run on this head.
- A field read that throws inside `_HeldKey` ==/hash calls `fatalError`, not a precondition, so it still traps under `-Ounchecked`.

## Not tested
- The strict comparison at `9dec3f55`.
- `NewPathReadsTheStructTests`: not yet compiled.
- `SwiftTLATests` as a whole: it does not build on this line, see Traps.

## Where a second state type is still used
1. `Sources/SwiftTLA/Runtime/Links/OwnedHolding.swift`, lines 20, 81 and 84: the owned step that doesn't run in place (`_systemStored`, `.snapshot`, `_systemModel()`). This goes when every owned step runs in place. The CI scan allows exactly these 3 lines.
2. The generated `Machine` in every model (`State`, `Snapshot`):
   - starts: `initialMachines`, `_initialStates`;
   - the successor loop: `_visitSuccessors`, `isEnabled`;
   - the old checker.

   Things already on the struct: invariants (`satisfies`, `satisfiesAll`) and per-parameter domains (`_swiftTLADomain_<method>_<n>()`, `(contains:)`).

   To list every start on the struct, run the initializer under `ChoiceScript` the way `forEachSuccessor` in `Runtime/AuthoredChoices.swift` does, instead of `withFirstChoices`.
3. Last outputs are still stored in the state. Dropping them changes what a check claims, so it needs an independent soundness review and a separate landing.

## Exact next step
```
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH   # any Swift 6.4 toolchain
git checkout claude/struct-names
scripts/generate-engine-machines.sh            # must print "fixed point"; commit any change
swift build --build-tests -Xswiftc -warnings-as-errors
swift test --skip-build --filter "StrictShapeComparisonTests|NestedOwnedKeyTests|NewPathReadsTheStructTests"
```
Expect more than 127 strict shapes. For any of the 12 shapes above that still differ, compare the step labels with the `.graph` file.

## Traps
- `SwiftTLATests` has no `SwiftTLAGate` plugin. Five fixtures in `Tests/SwiftTLATests/Semantics/LiveMachineFixtures.swift` don't compile (`WaiterHost`, `TickerRoom`, `MixedOnceGate`, `GatedHost`, `SlowHost`, used by `SettleCheckTests.swift`), so `swift test` can't build its runner. This came from a merge of main, not from this work. Either add the plugin to the target or move those fixtures to a target that has it.
- Generated code must not write `Swift.X`. A test fixture declares a type named `Swift` that shadows the module. Write `SwiftTLA.TLAValue.*` aliases instead.
- When a library signature that generated engine code calls changes, the regeneration can't build. Add a temporary shim with the old signature, regenerate, delete the shim, and regenerate again.
- Key witnesses hold the struct and never copy its fields. Every landing deletes what it replaces.
