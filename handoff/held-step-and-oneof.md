# Handoff: delete the single models' `_heldStep` (the old slow path)

## Goal and rule
Every generated step of a single model runs on the author's struct, in place. The old fallback, `_heldStep`, copied the
state onto a machine and back. It is deleted. A step that can't run in place is now a **compile error** from the macro
(`notInPlace`, code `unsupportedAuthoredStep`, in `Sources/Compiler/Backends/Swift/SwiftEmitter+Held.swift`). The rule
is "anything that compiles should work".

**Agreed rule for test models that stop building (25 Dec):**
- A model the module gate refuses: delete its run tests and fixture.
- A refusal that is a gap we mean to fix later (for example a model's own enum named `Int`): keep it as a "refused today"
  gate test in `Tests/GateTests/TurnReadingTests.swift` (see `ownIntEnumRefusedToday`).
- A model the gate accepts, but which sits in a target without the gate plugin: move it to a target that runs the gate.
  Don't delete it.
- Remove a deleted model's line from that target's `KnownGateGaps.swift`.

## Branches
- `claude/held-step-delete-wip` @ 66ef4ed4e is the deletion. Pushed. It is **not merged** with the newest
  `claude/actor-picks`.
- `claude/actor-picks` @ 493a4f296 (or newer) is the shared line. Merge it in before going on.
- Random `#oneOf` for main: project file `in-place/oneof-line.bundle` (b46dc3aa). Wait for the merge thread, after PR 704.

## Done on the WIP branch
- No library, demo, engine or service model reaches the old path any more. The engines are regenerated.
- These now run in place:
  - turns that write and then `return .pending` (`Model.Action.waits` is passed to `StmtReader.canRunInPlace`),
  - `Progress<Bool>` turns and `Bool?` turns (`InPlaceTurn.optional`),
  - models with an `@Refinement` (the gate's shape read drops refinement members),
  - inputs of models with services,
  - caught service errors (`InPlaceTurn.catches`),
  - kept arguments and kept results (merged from 994ea84a).
- Test models fixed or replaced:
  - AsksAboutOpening, and the asserts in a closure or a nested type, are now gate tests that expect the refusal.
  - NestedChoiceExecution now picks before it writes.
  - DescribedIntegerState, and four `OneOf` models in StructUnionShapeFixtures, became gate tests.

## Compiler paths found so far that only refused shapes use (delete them with their tests)
- A model's own enum named `Int` or `String`. The gate says "An enum is plain, `Int` or `String` here". This is a gap to
  fix later.
- A `OneOf` with a `String` or `Int` alternative. The gate says "Use records and plain enum cases as the alternatives of
  `OneOf`".
- A choice or `isEnabled` after a write, and an assert the macro can't read. The gate refuses these. Check whether the
  compiler still carries code for them.

## Not tested
- The full suite has not run on the WIP branch.
- **Next failing target:** `Tests/SwiftTLATests/Frontend/NativeAuthoredStateStorageFixtures.swift`, action `shift`. Not
  looked at yet. The errors that follow it are knock-on errors.
- `debugWhy` in SwiftEmitter+Held.swift is a temporary reason added to the error message. Delete it before the PR.

## How to find the next failing target
```
export PATH=/opt/swift/usr/bin:$PATH
swift build --build-tests --configuration debug -Xswiftc -assert-config -Xswiftc Debug 2>&1 \
  | sed 's/\x1b\[[0-9;]*m//g' | grep "error:" | grep "^/" | sort -u
```
The build stops at the first failing target, so the list comes one target at a time (about 10 min warm, 25 min cold).
For each `unsupportedAuthoredStep`:
1. Read the reason `debugWhy` gives. `notInPlaceStep` means the gate's read refused or couldn't read the step.
2. Find out whether the module gate refuses the model. Copy the file, keep only `import SwiftTLA`, and run
   `.build/out/Products/Debug-linux-x86_64/swifttla-export --check --output /tmp/o <file>`.
3. If the gate refuses it, apply the rule above. If the gate accepts it, make the step run in place
   (`memberInPlaceTurn` in SwiftEmitter+RunToCompletion.swift, or `inPlaceInputs`), or move the model.

Don't use a per-file `swifttla-export` sweep of all fixtures to make the list. It flags about 480 files, mostly because
types from other files read as errors.

## Then
- Run `swift test --skip-build`. Known failures unrelated to this work: the DictionaryKey export tests.
  `GeneratorHostNestingLimitTests` fails if the engines weren't regenerated.
- Merge `claude/held-step-delete-wip` into `claude/actor-picks`, and tell "Run every model on one machine".
- Still on the old machine, not part of this work: holders whose member links or holds copies (patch 10732adb2).

## Traps
- Never hand-edit `Sources/SwiftTLA/Engine`. Run `scripts/generate-engine-machines.sh` until it reports a fixed point.
  If the library won't compile because the checked-in engine files use a deleted symbol, add a one-line stand-in of that
  symbol marked `// BOOTSTRAP`, regenerate, delete the line, and regenerate again.
- After a merge, take the newer side's engine files, then regenerate.
- The lint hook rejects lines over 150 characters, and the commit fails silently: check `git log` after each commit.
- Copying `.build` between worktrees breaks the module cache.
- Commit as `219578+RoyalPineapple@users.noreply.github.com`.
