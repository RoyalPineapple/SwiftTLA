# Handoff: app entry points on the one runtime

Updated 2026-12-25 11:00 UTC. Repo: RoyalPineapple/SwiftTLA. Toolchain: Swift 6.4.3.

## What this work is
The app runs models on the author's struct through one protocol (`_LinkedModel`: `_take`, `_apply`, `_said`, `_turns`).
- Run loop: `_runOnModel` / `_ModelRun` in `Sources/SwiftTLA/Runtime/HeldModel.swift`.
- Hook: `LiveMachine._liveRunOnModel`. It is generated in `Sources/Compiler/Backends/Swift/SwiftEmitter+Held.swift` for single models and lives in `Checker/SystemMachine+RunOnModel.swift` for holders of `@Owned` members.
- Entry points that use it: `Machine.send` / `MachineRun.run` (`Runtime/LiveMachine.swift`), `MachineActor` / `SharedMachine.runHeld` (`Runtime/MachineActor.swift`).
- DirectRun and the second protocol (`_HeldMachine`, `_runHeld`) are deleted on this line.

## Branches
- `claude/actor-picks` at **fe0383b4**: the entry-points line for the second merge to main. It merges everyone's work up to 493a4f29: PR 689, the #oneOf holder patch, the assert gate fix 9b039a94, ceecdec from "Catch models that never settle", the demo/deli macro fixes 9029c16d and 699ad4bd, and the work below. Engine machines regenerated; `scripts/generate-engine-machines.sh` reaches a fixed point in round 1 with no diff.
- `claude/project-thread-2ogf8s-entry-wip`: same head (fe0383b4).
- `claude/project-thread-hvng2x` (first merge, PR 704): 197b9838 is the service fix for `_runHeld` (a turn that read a reply is a step; an app run with no gateway throws `ServiceWithoutGateway`). It passed outside review. My container test run of it was cut off and never finished.

## What builds and what is tested at fe0383b4
- The library, macros and engine (with `-warnings-as-errors`) build. `swift build --build-tests -Xswiftc -warnings-as-errors` passes for every target (see "Build result").
- **No tests have run on this head.** The last test runs were on 3439d674 (the Mac): all library and Testing tests passed except FairGroupSearchTests:174, which "Catch models that never settle" owns. CompositionShapeTests crashed (see below).

## What fe0383b4 adds over 3439d674 (untested)
1. A refused input after member turns used to recurse until the stack overflowed (review case WalkHall). Now the run stores the struct after the turns and lets the generic `MachineRun.run` say why. Every refusal comes before the first write, which the gate enforces.
2. The machine kept its own reference to the struct's collections while the run worked, so the first append on each input copied the whole collection. Now `_runOnModel` takes the struct as `consuming` and stores it on every way out (`stored` in `_ModelRun`). The generated `_liveRunOnModel` rebuilds the machine from a copy with empty collections first (`_released`). This covers single models only. Holders (`SystemMachine._liveRunOnModel`, `shape = self`) still copy. Not measured yet.
3. New test: `ReviewWalkHall` in `Tests/SwiftTLATests/Semantics/LiveMachineReview*.swift`.

## Next steps
```
git checkout -B entry origin/claude/actor-picks
swift build --build-tests -Xswiftc -warnings-as-errors     # read the whole log; macro errors print as "macro expansion @TLAModel:N: error:"
swift test --skip-build --filter "LiveMachineReviewTests|ComposedInputAdmissionTests|EveryInputLeadsToIdleTests|SettleCheckTests|ServiceCallTests|FairGroupSearchTests|RunsStayInCheck|NestedHolderTests"
swift test --skip-build --filter CompositionShapeTests     # crashes today at WO_O1_NNS / WO_L1_NON, see below
```
Or push and ask for a full CI run. Then measure one input's cost with a large array: a single model that appends on each input, at 10 and at 10,000 elements. It should stay flat.

## Known open items
- NestedHolderTests:11-12 (`heldHolderRunsInPlace`): a member turn that loops back and says an output is never taken in place. `Gate.writtenFields` returns nil for any `.send` (`Sources/GateCore/Gate+Declaration.swift`), so `memberInPlaceTurn` gives nil. Fix: let writes ignore sends, and count a turn that said something as a move (compare `_said` before and after).
- CompositionShapeTests crashes at `AuthoredStep.swift:104` ("Send the action to the machine") for WO_O1_NNS and WO_L1_NON. Linked holders and owned members that send on a given link still reach the old step. The fix comes with the shapes branch (`claude/project-thread-o53tkt-shapes`, 3121bf0a `_LinkedHolding.forward`). Don't copy it by hand.
- Still on the old machine: linked members (MachineActor with `@Linked`), queued messages, holders with links or copies, models with no actions, and process families (`locatesPosition` needs one process without a family).
- FairGroupSearchTests:174 belongs to "Catch models that never settle".

## Traps
- After a protocol change, the committed engine files don't compile. Add a temporary default in an extension, regenerate, delete it, then regenerate again.
- Build every target with `-warnings-as-errors` before pushing to a shared branch. A library-only build missed test-target breaks before.
- A full test build takes about 90 minutes in a 4-core container and fills the disk fast. Delete stale `.build` directories first. A disk-full build leaves truncated `.a`/`.o` files that need deleting.
- Rules from the maintainer: no undo or rollback of a refused step (a refusal after a write is a compile error); no slow fallback path; the struct is the state.

## Build result
fe0383b4: `swift build --build-tests -Xswiftc -warnings-as-errors` passed for every target in the container (5,979 s, Linux, Swift 6.4.3). No tests have run on this head. The next step is the test command above.

## CI failures on claude/actor-picks at fe0383b4 (run 51776276114, 25 Dec)

Written down, not chased. Fix them after the actor-picks branch merges main and 704.

- Docs job: Verification/Ledger/STATUS.md is stale (`python3 scripts/check-construct-ledger.py --write-status`); ledger case C02 cites `constraints` in Sources/SwiftTLA/Checker/MachineSimulation.swift and T03 cites "to name the model primitive" in Sources/GateCore/TurnSites.swift, and neither text is in those files any more.
- Demo models on Ubuntu: Demo/Models/Tests/DemoModelsTests/CameraAdoptionProofTests.swift:167 and :179, testCancelDeliversAfterCommitAndLateWriterCannotFinishANewerRecording, XCTAssertEqual failed. Also "Corrupted JSON, unexpected end of file" from an isolation client.
- Infinite Deli: Documentation/TheInfiniteDeli/Sources/04/Deli.swift:190: "An `@Outputs(of:)` method cannot say no to a member's turn" (the checks-before-writes rule); chapter 4 must be reordered.
- ordinary: 7 issues, in DictionaryKeyExtensionTests.swift:80 (sourceExportPreservesFormalKeyActionOrRejectsVisibleWitness, both .sameFile and .separateFile) and DictionaryKeyIdentityTests.swift:95 (sourceExportRejectsDictionaryKeyWitnesses, three witnesses): the expected diagnostic is missing.
- apple-platform-examples: Demo/MacApps/Tests/MacAppsTests/GeneratedAppleModelTests.swift:138, testSaveFailureAndLateCallbackCannotSaveAnotherRecording, XCTAssertEqual failed (the same camera behaviour as the Ubuntu demo failure).
