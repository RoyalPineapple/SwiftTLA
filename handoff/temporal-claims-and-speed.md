# Handoff: composed Checker temporal claims, refinement, edge speed

Repo: github.com/RoyalPineapple/SwiftTLA. Swift 6.4.3.

## Branches
- `claude/project-thread-if4ssk-refinement` (draft PR 696, head 6fdd0f418): temporal claims, refinement claims, first review fixes. Stacked on `claude/composed-checker`.
- `claude/project-thread-if4ssk-speed` (no PR yet, head 75c6d929a) = 696's head plus:
  - 2e9bc9131 merge of `claude/composed-checker` 68808a36, engine regenerated.
  - 104970f2d outer edge (Scratch/Composed/body.swift `DirectDrive`) drives the Checker in place: no copy per poll, closures instead of key paths, one turn buffer.
  - 1b3094146 refinement checked on steps a @Constraint turns away; TemporalCheck `reach` is linear (`spread`); properties without a condition skipped.
  - 75c6d929a `package _applyBeyondCheckedSizes` (Sources/SwiftTLA/Runtime/Links/BeyondCheckedSizes.swift) for the Checker's outer edge only; review fixes G1 (view + loop -> unavailable), R2b (Explore `overBudget` decided in `reportLimit`), planLoop -> `TemporalCheck.contradiction` -> checker bug; planted cases PlantedViewLabel, PlantedFirstFindingPastLimit.

## Tested
- At 1b3094146, generated mode: Strict 73 match / 21 decide more / 3 undecided / 0 differ.
- Planted cases agree with TLC (soundness/tools/tla2tools.jar in the project files, not the repo).
- Engine-models gate (`swift build --target SwiftTLAEngineModels`) passed on the models in 75c6d929a.

## Tested at 75c6d929a (25 Dec)
- Engine regenerates unchanged (fixed point on round 1); engine-models gate passes.
- Strict, generated and DIRECT=1: 73 match / 22 decide more / 4 undecided / 0 differ. PlantedViewLabel UNDECIDED, PlantedFirstFindingPastLimit DECIDES MORE, PlantedConstrainedRefinement matches TLC.
- Callgrind, release, ComposedGrid, same binary: composed DIRECT 4.22 billion instructions, today 2.35 billion. The engine thread measured 4.75 billion before the edge work. Where it goes now: Checker `_apply` 29% and `_take` 22% (the generated engine steps). The edge loop itself is small.
- Not yet: rerun of the reviewer's random corpus.

## Next step
```
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH
# Done at 75c6d929a: regenerate (fixed point), gate, strict both ways (0 differ).
```
- Measure the speed in release:
  ```
  swift build -c release -Xswiftc -enable-testing --product composed-scratch
  SPREAD=1 ONLY=ComposedGrid REPS=1 SIDE=composed DIRECT=1 valgrind --tool=callgrind <binary>
  ```
  For comparison, today's side is 2.36 billion instructions. The composed side was 4.75 billion before 104970f2d.
- Then open a draft PR for the speed branch, or merge it into PR 696's branch.
- Then send it for review: the recheck findings are in project files soundness/review-681/RECHECK-6fdd0f418.md.

## Open items
- Constraint refinement: the reviewer's 12 wrong "held" cases (ConstrainedRef, ActionConstrainedRef) should now be "violated". Rerun the reviewer's corpus to confirm.
- The `searchLoops` workaround goes once the own-process branch lands.

## Traps
- Never hand-edit Sources/SwiftTLA/Engine. Regenerate it with the script, which takes about 25 min.
- The script does not run the gate.
- The gate rejects an early `return` in a model function; use if/else.
- Concurrent `swift build`s on one .build corrupt it ("Corrupted JSON"). Run one at a time.
- The release scratch build needs `-Xswiftc -enable-testing`, because Strict.swift uses @testable.
- The SwiftLint commit hook limits lines to 150 characters.
- If a shared engine type's fields change, the generator won't build. Patch the generated files just enough to compile, build the generator, then run the script.

## Speed work, paused 25 Dec (head 117413574, WIP)
Profile of the composed Checker on ComposedGrid at 75c6d929a: release build, callgrind, 4.22 billion instructions. Today's checker: 2.35 billion. Shares are of the whole run:
1. About 23%: a copy and destroy of the whole Checker struct on every input (`CheckerVWOc` 13.7%, `CheckerVWOh` 9.5%, 179,702 times).
   - Cause: the generated `_apply` passes the closure-captured `self` to `OwnMachine._admits` inside `_stepInPlace`. The disassembly shows memcpy and `WOc` right before `_admits`.
   - Fix: 117413574 moves the admit check before the closure (SwiftBackend+System `inPlaceStepSource` returns `admits`; SwiftEmitter+Held emits `admitsDirect` before `_stepInPlace`).
   - Status: the engine is NOT regenerated with it, and it is not built or measured.
2. About 17%: `_OwnedTurn` copies and destroys, 8.6 million copies. `_OwnedTurn` holds `inner: [_OwnedTurn]`, so every copy retains.
   - About half come from the edge (body.swift `DirectDrive.takeTurn`, which collects the turns into an array every poll).
   - The other half come from the generated `_swiftTLAAuthoredTurn` / `_swiftTLATakeInPlace` in TemporalCheck and FairLoopSearch.
   - Ideas: make the turn a small trivial value, as "Build the composed runtime" does in SlotHolderExpansion.swift; or avoid the per-poll array.
3. About 6%: a Dictionary<AnyHashable, Int> lookup in the edge (`ComposedRun`, the identity of a state: AnyHashable ==, generic metadata). A typed key or a 64-bit fingerprint would avoid it.
Retain and release (27% in all) sit mostly inside these three.

### Next step
```
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH
scripts/generate-engine-machines.sh       # regenerate with 117413574's emitter; commit the Engine diff
swift build --target SwiftTLAEngineModels
swift build --product composed-scratch && STRICT=1 .build/out/Products/Debug-linux-x86_64/composed-scratch   # expect 0 differ, also with DIRECT=1
swift build -c release -Xswiftc -enable-testing --product composed-scratch
SPREAD=1 ONLY=ComposedGrid REPS=1 SIDE=composed DIRECT=1 valgrind --tool=callgrind .build/out/Products/Release-linux-x86_64/composed-scratch
```
Expect about 3.25 billion instructions if cause 1 is gone. If `CheckerVWOc` still appears, try making `_admits` take `borrowing`. Put each later fix on its own commit with its instruction count. A trap: the "Corrupted JSON" line in build logs is harmless, but never run two `swift build`s at once.

## Update 25 Dec evening (speed branch head de83ecb1b)
- Fix 1 is landed and measured: 117413574 (emitter) and 652739a96 (regenerated engine).
  - ComposedGrid, release, callgrind, composed run in place: 4.22 -> 3.19 billion instructions. Today's checker: 2.35 billion.
  - Strict in place: 73/22/4, 0 differ.
- Fix 3 is committed as de83ecb1b: a typed `[Snapshot: Int]` seen table when there is no view. Its measurement is pending: release build, then the same callgrind command.
- Fix 2 is not started. `_OwnedTurn.inner: [_OwnedTurn]` makes every turn copy retain; the fix needs a runtime type change.
- Next:
  1. Measure fix 3.
  2. Merge claude/composed-checker (de511e99, which has moved past our merge base) into the speed branch. Regenerate the engine and run strict.
  3. Push the result to claude/composed-checker.
  4. Run the side-by-side at BUDGET=2000000 in release.
