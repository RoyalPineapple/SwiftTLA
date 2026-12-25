# Handoff: delete the single models' `_heldStep`, and random `#oneOf`

## Goal
Every generated step of a single model runs on the author's struct, in place. The old fallback, `_heldStep` in
`Sources/Compiler/Backends/Swift/SwiftEmitter+Held.swift`, copies the state onto a machine, steps it, and copies it back.
It goes. A step that cannot run in place becomes a compile error. The rule is "anything that compiles should work".

## Branches
- `claude/actor-picks` @ 493a4f296 is the shared line for this work. It holds the merge of PR 689, the holder patch
  10732adb2, the gate fix 9b039a94 and ceecdec from "Run every model on one machine". Engines are **not regenerated**
  and it is **not built** at this head. The other thread regenerates and builds on its next merge.
- `claude/held-step-delete-wip` @ 768d147f8 is the deletion. It sits on 342e09d0f, which is based on 10732adb2. It does
  not hold 9b039a94 or ceecdec yet. Merge `claude/actor-picks` into it first.
- `#oneOf` for main: the project file `in-place/oneof-line.bundle` at b46dc3aa. Wait for the merge thread's go-ahead,
  after PR 704.

## What the WIP branch does
- `heldSource` throws `notInPlace` (`unsupportedAuthoredStep`) for any input that isn't in `inPlaceInputs()` and any
  turn that isn't in `inPlaceTurnNumbers()`. `_heldApply` and `_heldTake` only call the author's method. `_heldStep` and
  `_isMove` are deleted. The 40 engine files are regenerated; no engine model hits the new error.
- `Progress<Bool>` turns run in place (`memberInPlaceTurn` / `inPlaceTake` in SwiftEmitter+RunToCompletion.swift).
- AsksAboutOpening's `late` (isEnabled after a write) was removed from `Tests/CompositionShapeTests/EnabledInPlaceTests.swift`.
  It is now `TurnReadingTests.enabledAfterAWriteRefused`. CompositionShapeTests has no module gate plugin, so only the
  module gate refused it there.

## Tested / not tested
- Tested before the deletion: the whole suite with a counter in `_heldStep` (HELDSTEP_PROBE). Only AsksAboutOpening and
  ServiceLock (`Tests/CheckFixtures/ServiceCallFixtures.swift`, a model that awaits a service) still reached it.
- NOT tested: the WIP build fails. `Demo/Models/Sources/MergeAlgorithm/SortedMerge.swift` `pick` (returns
  `Progress<Bool>`, writes before `.pending`) hits `notInPlace` even with Progress<Bool> support. The cause hasn't been
  found yet. Next check: which guard in `memberInPlaceTurn` returns nil for it (`inPlaceSteps`, `storesFrames`,
  `locatesPosition`, `writtenFields`). Other demo targets may fail behind it, because the build stops at the first one.
- ServiceLock: `inPlaceInputs()` returns nothing for models that await services. Waiting on the kept-locals service
  step 994ea84a (branch `claude/links-generated-candidate-kept-locals`, thread "Run linked models on one shared
  protocol") to go green. Merge it, then re-run.

## Next steps
1. `git checkout claude/held-step-delete-wip && git merge origin/claude/actor-picks` (and 994ea84a once it's green).
2. Regenerate the engines: `scripts/generate-engine-machines.sh`, which must say "fixed point". Trap: if the library no
   longer compiles because the checked-in engine files use a deleted symbol, temporarily add a one-line stand-in of that
   symbol marked `// BOOTSTRAP`, regenerate, delete the line, and regenerate again.
3. `export PATH=/opt/swift/usr/bin:$PATH; swift build --build-tests --configuration debug -Xswiftc -assert-config -Xswiftc Debug`
   (about 25 min cold). Fix each model that hits `unsupportedAuthoredStep`: make it run in place in the generator, or
   reorder the model if it really writes before a refusal.
4. `swift test --skip-build`. Known failures unrelated to this work: the DictionaryKey export tests (fixed on the shared
   line by 96514f79). `GeneratorHostNestingLimitTests` fails if the engines weren't regenerated.
5. Still on the old machine, not yours: holders whose member links or holds copies (patch 10732adb2 sends them to the
   step path). List of what's left: project file `in-place/fallbacks.md`.

## Traps
- Never hand-edit `Sources/SwiftTLA/Engine`; regenerate.
- Copying `.build` between worktrees breaks the module cache: delete it and rebuild.
- `FileHandle(forWritingAtPath:)` returns nil for a missing file: `touch` the probe file first.
- Commit as `219578+RoyalPineapple@users.noreply.github.com`.
