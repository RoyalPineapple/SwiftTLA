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

## Not tested at 75c6d929a
- The regeneration was stopped after round 1, so the fixed point is not confirmed.
- Strict was last run on the commit before the planLoop fix. It showed 11 loop claims as undecided, caused by a guard that read the loop's group before it was set. The fix is in 75c6d929a but has not been run.
- In-place (DIRECT=1) strict and callgrind have not been run with the new edge entry.

## Next step
```
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH
scripts/generate-engine-machines.sh            # expect "fixed point"; commit any diff
swift build --target SwiftTLAEngineModels      # the gate
swift build --product composed-scratch
STRICT=1 .build/out/Products/Debug-linux-x86_64/composed-scratch            # expect 0 differ
DIRECT=1 STRICT=1 .build/out/Products/Debug-linux-x86_64/composed-scratch   # same
```
- Expect PlantedViewLabel = UNDECIDED and PlantedFirstFindingPastLimit = DECIDES MORE.
- Then measure the speed in release:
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
