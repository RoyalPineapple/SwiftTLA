# Handoff: moving tests off the generated `.Machine` API, and the deletions

## Where the work is
- Branch `claude/project-thread-n0v5t2-test-runs`, head `cd26adf15`. Draft PR 709, based on `claude/project-thread-o53tkt-shapes`. Its merge base with that branch is `43915d578`.
- Status at `cd26adf15`: the full build is clean on Linux, and every changed test file passes (129 + 32 tests). PR 709 MERGED into the shapes branch (25 Dec 10:22 UTC).
- Build on Linux:
  `export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH; swift build --build-tests`
  - A full build takes about 80 minutes.
  - Any change under `Tests/ModelRunSupport` recompiles all of `SwiftTLATests`, which takes about 30 minutes.
  - Run long builds with `setsid nohup` so a session restart doesn't kill them.

## What is on the branch
- `Tests/ModelRunSupport/ModelRun.swift` runs an author's struct through the model protocol only (`_LinkedComposable`).
  - `send(input)` takes the input, then the model's own steps until none can run, picking at random when several can. The old machine's `send` did the same.
  - It also has `step`, `runToCompletion`, `isEnabled`, `formal`, `formal(_ variable:)` and `successors`.
- `ModelExpansion` changes:
  - A public or package model gets its settings-only init at its own access. Swift's memberwise init is internal at most, so this is what lets another module build the struct.
  - A model whose only steps are process turns gets the protocol. A model with no step at all does not.
  - Generated code names `SwiftTLA._LinkedKey` and `_NoOutput`, so a model with its own nested `Swift` type still compiles.
- The engine is regenerated with `scripts/generate-engine-machines.sh`. Never hand-edit `Sources/SwiftTLA/Engine`.
- About 25 test files now use `ModelRun`. List them with `git diff 43915d578 --stat -- Tests`.

## What is left (the 499 files that use the generated `.Machine` API)
Groups and counts are in `/mnt/project-files/cleanup/test-files.md`. Block lists are in `cleanup/test-files-blocks.md`.

| Group | Files | Needs |
|---|---|---|
| Checker (graphs, export, reports) | ~281 | A test entry on the composed Checker. They move with `#check`, not with ModelRun. |
| Need extras on the struct | 59 | Starts, runnable inputs, and claims by name (see the next section). |
| Process families (`@Process` with `@In(...) process:`) | e.g. StructuredAlgorithm, ConfiguredProcessExport | `loadsFromStruct` (WiredSystemSyntax.swift:996) refuses them, and `_authoredTurn` needs exactly one process. |
| Models the struct doesn't load | e.g. StandardFoldLibrary's `LocalFoldShadowModel` | Find out why `singleLinkedMembers` (ModelExpansion.swift ~706) returns nil for them. |
| Machine-only members | SortMoveFrame (`stepBound`), TemporalMark (`temporalPropertyIds`), FinishedProcessOutput, HourClock (`GeneratedMachineError`) | The one `Refusal` type, or delete the test if it covers only the machine. |
| Held or owned internals | 29 (list in blocks file) | Delete them together with the old runtime. |
| External packages, refinement, runtime API | ~75 | By hand, after the switch. |

## The extras the 59 files need (nobody else owns these)
1. **Starts.**
   - Today the starting states come only from `Machine.initialMachines` and `initialOutcomes`.
   - To build this, run the struct's init under `forEachSuccessor` (AuthoredChoices.swift) in place of `withFirstChoices`. That gives one start per `#anyOf` combination.
   - Delete the Machine version in the same landing.
2. **Runnable inputs.**
   - Each parameter already has a generated domain: `_swiftTLADomain_<method>_<n>()`.
   - Generate a list of all inputs from those domains on the struct. Then "enabled" is `_apply` on a copy of the struct.
   - Delete `Machine.isEnabled` and `enabledActions` in the same landing.
3. **Claims by name.**
   - Invariants and reachable claims exist as `_linkedClaims` on branch `claude/project-thread-2ogf8s-answers` (249444d8), not merged. They are generated in `SwiftBackend+AuthorAnswers.swift`, with the library side in `LinkedClaims.swift`.
   - The struct also has `satisfies(_:)` and `satisfiesAll`.
   - Assumptions on the struct are missing.

## Deletions at each merge (measured at 8780191d)
- **Old runtime merge:**
  - About 8,450 hand-written lines: the SystemMachine family 3,673, DirectRun, most of LiveMachine, the internals of MachineActor, the slow form of `_OwnedHolding`, the system emitter 983, the old-machine emitter members 286, and linked reduction about 2,460.
  - About 6,900 generated lines.
  - 3,621 test lines deleted outright. 50 more test files need edits.
- **Later merges:** today's checker loops and the 11 engine models that only those loops use, then the checking surface of the generated `Machine` (about 19,800 generated lines). Details are in `cleanup/final-cut.md`.

## Traps
- Converting a test can change what it tests. The old machine starts from the compiled formula, not from the author's init. Two cases so far:
  - `SequenceMapping` traps on `1...0` in the author's own init. The new test `ChildProcessCheckTests.trappingInit` expects `#check` to report a crash "building the initial states". It confirmed the bug: today's check says held. The test sits inside an outer `withKnownIssue`; remove that wrapper when the struct's init builds the start.
  - `ModelRun.send` had to run the model's own steps after the input to match the old machine.
- Never disable or skip a test to get green. Delete a test only when it covers code that is itself being deleted.
- Commit identity: `RoyalPineapple <219578+RoyalPineapple@users.noreply.github.com>`.

## Update 25 Dec ~12:30 UTC: starts and inputs on the struct (paused until PR 704 lands)
- Branch `claude/project-thread-n0v5t2-struct-extras`, head `e1a670ddb`. It is built on PR 709's head `cd26adf15`, has no PR yet, and should be opened after 709 merges.
- **What it adds:**
  - `SwiftTLA._everyStart(_:)` (AuthoredChoices.swift): runs the author's init once for each `#anyOf` combination. A combination the init refuses is skipped.
  - `_InputDomain` protocol with `_visitInputs`, written by the macro for single models. The generated machine's `_visitActionCandidates` now calls the same static `Machine._visitInputs(of:_:)`, so there is one input list, not two.
  - In ModelRun: `starts { X() }`, which drops equal starts; `inputs()`; and `enabledInputs()`.
  - The engine is regenerated.
- **Status:** the full build is clean on Linux, and every changed test file passes (132 + 32).
- **Untested:** `inputs()` and `enabledInputs()`. No test calls them yet; the first file moved onto them is their test.
- **Moved here:** InitializerFieldIdentityTests and GeneratedInitialStateNestingTests' start-order test. The supplied-start test (`makeMachine(state)` / `invalidInitialState`) covered only the machine's own check of a supplied start, so it was deleted.
- **Trap:** `ModelRun(X())` for a model with `#anyOf` traps outside a check (`_anyOf` needs a ChoiceScript). Use `ModelRun.starts { X() }` instead.
- **Next files**, in order:
  - Only starts: GeneratedBooleanOperator, QuantifiedDictionaryRead, SequenceIndexConversion, DependentInitializationOutputProof, NativeReportOutcomeFixtures, InventoryCache.
  - Only enabled inputs: SingleLaneBridgeCorpusStateGraph, ActionPrimitiveBinding, EnabledActionPayload.
  - Claims next. Invariants can use the struct's generated `satisfies(_:)`. Reachable claims are `_linkedClaims` on the unmerged branch `claude/project-thread-2ogf8s-answers` (249444d8). Assumptions on the struct are missing.
  - DictionaryConfigurationTests needs `assumptionsHold` and the preferred start, so it waits.

## CI speed (25 Dec)
- **Where the time goes** (run 51789670203): build time dominates every job.
  - ordinary: 61 min in total, of which 39 min build and 15 min tests.
  - ordinary-testing: 58 min in total. It builds two products one after the other (22 + 27 min), then runs 6 min of tests.
  - linked-run-tests: 52 min in total, of which 50 min build and 6 s tests.
- **Cause.** On Swift 6.4.3, `-Xbuild-tools-swiftc -O` no longer reaches the macro plugins, the compiler modules they link, or swift-syntax. Under both `swiftbuild` and `native`, they compile with `-Onone`; the verbose compile lines show it.
  - There is no prebuilt swift-syntax for this toolchain on Ubuntu 24.04: the prebuilts manifest returns 404.
  - Swift-syntax already comes from the `.build` cache, so CI does not recompile it.
  - A release build of the model macro took more than an hour locally, so building it on every run costs more than it saves.
- **PR 715** (branch `claude/project-thread-n0v5t2-ci-speed`) runs LinkedRunTests inside the ordinary job, from that job's build, and deletes the separate job.
  - The deleted job is not a required check. Required checks are `swift-tests`, `apple-platform-examples` and `canonical-corpus-export`.
  - It saves about 50 runner-minutes per run, but almost no wall-clock time, because ordinary already finishes last.
  - The PR's own `swift-tests` check is red only from a run that still saw the PR as a draft.
  - Its real test run is manual run 51822144525 at `f36e272a5`.
- **Optimized compiler** (branch `claude/project-thread-n0v5t2-ci-opt-compiler`, `b94db1c64`). Not timed yet.
  - When `SWIFTTLA_OPTIMIZE_COMPILER=1`, Package.swift adds `-O` in debug to every macro target and to the compiler targets: CheckedModel, Compiler, CompilerStack, CompilerSupport, DeclarationExpansion, FormalStrings, GateCore, ModelExpansion and OutputGraph.
  - CI sets the variable only in the jobs that build this package as the root package (swift-test-suites and linked-run-tests). A package that depends on this one never sets it, so it never sees the unsafe flag.
  - **To time it:** after other CI is idle, run `gh api -X POST repos/RoyalPineapple/SwiftTLA/actions/workflows/ci.yml/dispatches -f ref=claude/project-thread-n0v5t2-ci-opt-compiler`. Then compare the "Build complete! (N secs)" lines in the ordinary and ordinary-testing jobs with run 51789670203: 2,342 s for ordinary, and 1,328 + 1,649 s for ordinary-testing.
  - Keep it only if it saves at least 10 minutes per run. If it lands after PR 715, drop its env line on the deleted linked-run-tests job.

- **Optimized compiler: DROPPED.** The timed run was 51844543665 at `a1df23a18`.
  - ordinary-testing took 55 min against 37. Its builds took 1,516 + 1,349 s against 875 + 989 s.
  - ordinary took longer than its earlier 62 min.
  - Compiling the compiler with -O costs more than the faster macro expansion saves.
  - The branch stays unmerged as the record.
- PR 715 merged (713c5da2). It saves about 52 runner-minutes per run; a full run still takes about 62 min.
