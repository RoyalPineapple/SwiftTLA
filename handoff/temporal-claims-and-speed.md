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
