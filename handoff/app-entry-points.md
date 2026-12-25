# Handoff: app entry points on the one runtime

Updated 2026-12-25 09:05 UTC. Repo: RoyalPineapple/SwiftTLA. Toolchain: Swift 6.4.3.

## What this work is
The app runs models on the author's struct through one protocol (`_LinkedModel`: `_take`, `_apply`, `_said`, `_turns`).
- Run loop: `_runOnModel` / `_ModelRun` in `Sources/SwiftTLA/Runtime/HeldModel.swift`.
- Hook: `LiveMachine._liveRunOnModel`. It is generated in `Sources/Compiler/Backends/Swift/SwiftEmitter+Held.swift` for single models and lives in `Checker/SystemMachine+RunOnModel.swift` for holders of `@Owned` members.
- Entry points that use it: `Machine.send` / `MachineRun.run` (`Runtime/LiveMachine.swift`), `MachineActor` / `SharedMachine.runHeld` (`Runtime/MachineActor.swift`).
- DirectRun and the second protocol (`_HeldMachine`, `_runHeld`) are deleted on this line.

## Branches
- `claude/actor-picks`: the entry-points line for the second merge to main. The last head I pushed is d870a6e4. Others have pushed since (b2318890, ceecdec).
- `claude/project-thread-2ogf8s-entry-wip` at aafd8012: my newest work, on d870a6e4. **Untested.** The library builds; the test build hadn't finished.
- `claude/project-thread-hvng2x` (first merge, PR 704): 197b9838 is the service fix for `_runHeld` (a turn that read a reply is a step; an app run with no gateway throws `ServiceWithoutGateway`). It passed outside review. Its container test run hadn't finished.

## What aafd8012 changes (untested)
1. A refused input after member turns used to recurse until the stack overflowed (review case WalkHall). Now the run stores the struct after the turns and lets the generic `MachineRun.run` say why. Every refusal comes before the first write, which the gate enforces.
2. The machine kept its own reference to the struct's collections while the run worked, so the first append on each input copied the whole collection. Now `_runOnModel` takes the struct as `consuming` and stores it back on every way out (look for `stored` in `_ModelRun`). The generated `_liveRunOnModel` rebuilds the machine from a copy with empty collections first (`_released`). This covers single models only. Holders (`SystemMachine`) still copy.
3. New test: `ReviewWalkHall` in `Tests/SwiftTLATests/Semantics/LiveMachineReview*.swift`.

## Next steps
```
git fetch origin claude/actor-picks claude/project-thread-2ogf8s-entry-wip
git checkout -B entry origin/claude/project-thread-2ogf8s-entry-wip
git merge origin/claude/actor-picks          # take others' heads
git cherry-pick 9029c16d 699ad4bd            # demo/deli macro declarations (from the merge thread)
scripts/generate-engine-machines.sh          # emitter changed; then: scripts/generate-engine-machines.sh --check
swift build --build-tests -Xswiftc -warnings-as-errors
swift test --skip-build --filter "LiveMachineReviewTests|ComposedInputAdmission|EveryInputLeadsToIdle|RunsStayInCheck|NestedHolderTests|FairGroupSearchTests"
```
Then push to `claude/actor-picks`. Measure the cost of one input with a large array: a single model that appends on each input, at 10 and at 10,000 elements. It should stay flat.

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
