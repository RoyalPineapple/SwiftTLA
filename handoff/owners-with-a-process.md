# Handoff: owners with their own process, and #check through the composed Checker

Status as of 25 Dec 2026, 09:05 UTC. Work is paused for the usage limit.

## Branches
- `claude/project-thread-2pr0l5-composed-checker-own`, head `ceee2fca`. It is built on `claude/composed-checker` at 872de846, which already holds the answers work. On top it adds:
  - the second-recheck fixes;
  - `LinkedCheck`;
  - the `#check` hook;
  - the OS_* shapes;
  - two build fixes.
- `claude/project-thread-2pr0l5-own-process`, head `a80886d5`: the second-recheck fixes alone, on the shared line.
- `claude/project-thread-2pr0l5-composed-own`: an abandoned attempt on the trial line. Ignore it.

## What it does
- `Sources/SwiftTLA/Checker/Links/LinkedCheck.swift` is the only run that drives the composed Checker (the engine model `Checker`) through `LinkedComposition`. The author's struct is the state, and there is no system machine.
  - It judges invariants, constraints, action constraints, assumptions and stops.
  - It judges `@Reachable` only after a finished search.
- `Sources/Testing/ComposedCheckChild.swift`: `#check` on a model whose steps call owned members used to be refused (`composerOnlyRefusal`). It now runs `LinkedCheck` and writes an ordinary `CheckReport`.
- Remaining limits ("dents"), each a known refusal rather than a wrong answer:
  - temporal claims give `undetermined`;
  - `claims:` and `fairness:` are refused;
  - a model may have only one start;
  - the inputs come from the system machine's `inputCandidates()`.
- Tests: `OwnStepShapeTests` (OS_Desk, OS_Porter, OS_Hall, OS_Reader; OS_Reader is case E, where TLC finds 39 states and 46 steps), `StepCallingMemberCheckTests`, and `AuthorModelCheckTests` (now on `LinkedCheck`; the copies in the tests are deleted).

## Tested and not tested
- The library and engine machines build. The engine regenerates to a fixed point with `scripts/generate-engine-machines.sh`.
- The full `swift build --build-tests -Xswiftc -warnings-as-errors` had NOT finished when it was stopped. The last run had passed the two fixes above and had no errors at 78 of 176 steps.
- NONE of the new tests has been run.
- `Tests/Fixtures/OwnStepShapes/*.graph` was never recorded, so `OwnStepTLCTests` and the graph check in `OwnStepShapeTests` fail until it is.
- There has been no independent break-test. The soundness rule says it must not merge until someone who didn't build it has tried to break it.

## Next steps
1. Build:
   ```
   swift build --build-tests -Xswiftc -warnings-as-errors
   ```
   It takes 60–90 minutes on 4 cores. Fix any errors.
2. Record the TLC graphs. This needs the finite-graph tools (`scripts/setup-finite-graph-tools.sh`):
   ```
   mkdir -p Tests/Fixtures/OwnStepShapes
   COMPOSITION_SHAPES_RECORD=1 FINITE_GRAPH_TOOL_ROOT=<tools dir> swift test --skip-build --filter ownStepGraphsAreTheHeldGraphs
   ```
   Check the counts: OS_Desk 4 states / 3 steps, OS_Porter 2/1, OS_Hall 3/2, OS_Reader 39/46. Then commit the four `.graph` files.
3. Run the new tests:
   ```
   swift test --skip-build --filter "OwnStepShapeTests|StepCallingMemberCheckTests|AuthorModelCheckTests|OwnStepTLCTests"
   ```
4. Send the branch for an outside break-test of `LinkedCheck` and the `#check` hook.
5. Later:
   - take `LinkedCheck` to every kind of model, and make Scratch's `ComposedRun` call it;
   - remove the limits listed above;
   - build the macro half of "await an owned member's answer".

## Traps
- Never hand-edit `Sources/SwiftTLA/Engine`; run the generator. If the engine machines don't compile against the runtime after a merge, bootstrap the generator:
  - use an Engine dir that compiles;
  - stub `engineSharedDeclarations`;
  - run `swift build --product swifttla-generate`;
  - regenerate until nothing changes.
- `claude/composed-checker` has two compile errors that this branch fixes:
  - `5c02452d` renames a private `Arrival` in `ArrivalReviewTests`, which clashed with a fixture model;
  - `ceee2fca` fixes the backticked claim names in `linkedClaims(of:)`.
- A "Corrupted JSON" internal error in the build log comes after a real compile error in the same batch. Look above it.
- Don't add data files to test targets without an `exclude`.
