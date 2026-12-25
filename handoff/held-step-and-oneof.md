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
- WIP branch head 00071ba95 (pushed). It holds the kept-locals service step 994ea84a, merged by hand in
  `memberInPlaceTurn`. Fixed on it, each pushed: `.pending` after a write is a wait (`Model.Action.waits`); `Bool?`
  turns; a refinement no longer stops the gate's shape read; inputs of models with services run in place. Asserts in a
  closure or a nested type, and a model-declared enum with no case, are refused at compile time (fixtures moved or
  changed to gate tests).
- WIP head pushed (after 80c099b81): caught service errors run in place (bcf0da03, from the kept-locals thread);
  NestedChoiceExecution reordered; DescribedIntegerState deleted (gate refuses it).
- BLOCKER: the test targets without the gate plugin hold models that the module gate refuses, or that it never judged
  (`Tests/SwiftTLATests/KnownGateGaps.swift` 131, `Tests/CompositionShapeTests/KnownGateGaps.swift` 115). Their steps ran
  on the old machine; now they don't compile. Next failure: `Tests/SwiftTLATests/Frontend/StructUnionShapeFixtures.swift`
  (4 models whose `OneOf` alternatives are String/Int, which the gate refuses). Deleting those tests needs the person's
  approval: auto mode blocked it. How to treat the whole tail was asked of the person.
- `debugWhy` in SwiftEmitter+Held.swift is a temporary reason appended to the not-in-place error. Delete it before
  the PR.

## Next steps
1. `git checkout claude/held-step-delete-wip && git merge origin/claude/actor-picks` (994ea84a is already in).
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

## Sorting refused test models (asked 25 Dec 10:48; no deletion until the person answers)
- DescribedIntegerState is back (5df475d36). "Fix what trips up new users" may make the gate accept a model's own `Int` enum.
  Compare its list before deleting anything.
- A per-file `swifttla-export --check` over both plugin-less targets flags 480 files. Too noisy to use: each file is checked
  alone, so types from other files read as errors, and module rules (for example `typealias Array`, `extension Int`) stop a
  whole-module run. A real list comes only from the build, one failing target at a time.
- Known so far: StructUnionShapeFixtures (4 models: `OneOf` with a String or Int alternative, refused by "Use records
  and plain enum cases"); DescribedIntegerState (own `Int`/`String` enums).
- 10:50 UTC, from "Fix what trips up new users": PR 704 doesn't change the gate. A model's own `Int`/`String` enums and
  `OneOf` with String/Int alternatives stay refused. Its proposal is that such tests become tests of the refusal (gate
  tests), not deletions. Still waiting on the person's answer to the card.
- 10:50 UTC the person picked option A: delete tests of models the gate refuses, and move models it accepts to targets
  that run the gate. Refusals that are gaps to fix later (for example an own `Int` enum) become "refused today" gate tests
  (`TurnReadingTests`). Keep a list of compiler paths that serve only refused shapes, to delete with them: so far own
  `Int`/`String` enums, and `OneOf` with String/Int alternatives. Head 66ef4ed4e.
