# Handoff: the second merge's fixes (25 Dec 2026, ~18:40 UTC)

Thread: "Run every model on one machine". Repo: github.com/RoyalPineapple/SwiftTLA. Swift 6.4.3.

## Branches
- `claude/project-thread-o53tkt-merge2`: the second merge. Last head pushed from this thread: `c9a6925df`. The merge
  thread has since moved it to `4e99f6697` (main with 712 merged in).
- `claude/project-thread-o53tkt-merge2-wip` @ `d0223ce65`: this thread's WORK IN PROGRESS, which is `4e99f6697` plus the
  commits below. It has not built yet. Push to merge2 only after the suites below pass. Squash the "WIP" commits first, or
  reword them.

## What the WIP holds
1. **B1 (review of merge2, HIGH, wrong held).** `SystemMachine.insideSteps` (Sources/SwiftTLA/Checker/SystemMachine.swift):
   the turns of the model's own part (the box with role "self") no longer set `busy`. This matches `_holdsActions`, the
   run on the struct, and the export's busy guard.
   Tests:
   - The review's holders are in Tests/CompositionShapeTests/OwnStepShapes.swift: OwnTick, OwnTickW, OwnSpin, OwnSay.
   - OwnStepShapeTests: `#check`'s graph and the composer's graph against TLC.
   - GateTests/OwnStepTLCTests: TLC counts. OwnTick 4/4, OwnTickW 8/10, OwnSpin 4/6, OwnSay 9/15 (the review's TLC count).
   - TLC graphs not recorded yet: run with `COMPOSITION_SHAPES_RECORD=1` (below), check the counts, commit
     `Tests/Fixtures/OwnStepShapes/Own*.graph`.
2. **B2 (MEDIUM).** Fixed in `c9a6925df`: a refused send leaves the startup turns pending (trial `_apply` first).
   QuietMemberTests pass.
3. **H8 (review-710, HIGH on main).** Tests/CompositionShapeTests/RoomForHandlerSends*.swift expect 10 states on `#check`
   and on the composer. If `#check` gives 11, the reviewer's fix is to build `_mostSends` from the gate's
   `Stmt.mostMessages(in:)`, as ModelExpansion.swift:740 does.
4. **PON step names.** The fixed turn list (`_swiftTLATurns`) now carries a member's own turn as `inner`, through
   `_fixedOwnedTurn` / `SystemMemberMachine._fixedOwnedTurns`. The graphs were already right; this fixes the names
   (e.g. `m_finish`, not `m_inner_1`).
5. **15 composer traps become refusals** (LinkedComposable.swift):
   - `compose` stops before reading the state of a model whose members it can't read.
   - `owned(_:)` marks its holder unread at once.
   - A new overload marks owned copies of a links holder (`Machine._takesMemberTurns`) as unread.
   These shapes now report memberNotComposable (111).
6. **Build fixes the merge left.**
   - Two LinkedCompositionTests callers were missing `uncountable:`.
   - Eight holder fixtures (CappedHost, CollectorHost, RePokeHost, ArrayStutterHost, ReviewDice*) moved to
     Tests/CheckFixtures/LiveMachineHolderFixtures.swift. A model with members needs the gate plugin's record.
     SwiftTLATests now depends on CheckFixtures.

## Shape counts, and what they measure
- ComposedShapeTests measures the composer, the new path. It runs only in tests: `#check` does not use it yet.
  At `c9a6925df`: 162 of 195 match TLC strictly.
- compiledShape measures `#check`'s own search on SystemMachine. The 13 AW shapes fail there with memberMismatch, while the
  composer matches TLC on them.
- The 18 T_OC and WL_OC shapes listed as "matches" never matched.
  - Until 778aaf8d0 they were listed as copiesNeedIDs.
  - The next gap is that a holder of links with owned copies has no composer view (`holdsOnlyLinked` requires
    `!member.isCopies` for owned members).
  - Their listing waits for the coordinator.

## Next steps
```
export PATH=/opt/swift-dl/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH   # or any Swift 6.4.3
./scripts/setup-finite-graph-tools.sh --tool-root $PWD/.build/finite-graph-tools --skip-inputs
export FINITE_GRAPH_TOOL_ROOT=$PWD/.build/finite-graph-tools
swift build --build-tests -Xswiftc -warnings-as-errors            # 30-60 min on 4 cores
COMPOSITION_SHAPES_RECORD=1 swift test --skip-build --filter OwnStepTLCTests   # record the Own* graphs
swift test --skip-build --filter "OwnStepShape|RoomForHandlerSends|QuietMember|AssertingMember|LiveMachineReview|SettleCheck"
COMPOSED_SHAPES_REPORT=/tmp/rep.txt swift test --skip-build --filter "CompositionShapeTests|ComposedShapeTests"
grep -c " matches " /tmp/rep.txt
```
Then:
- In the three old-path tests (compiledShape, recordedRunsArePathsOfTheCheck, aRuntimeThatLosesAnUpdateIsCaught), list
  the 13 AW shapes with the reason "#check's old search throws memberMismatch; the composer matches TLC; no run evidence
  yet".
- Fetch and merge merge2, then push there. Tell "Merge the open pull requests" the head, and ask "Prove our checks are
  sound" to recheck B1, B2 and H8.
- After that, send the coordinator a scope for moving `#check` straight to the composed Checker on the composer (reading
  only, no building).
- Still to do: add the idle guard as an antecedent of the NoUnacceptedMessage claim
  (soundness/review-export-idle/REPORT.md).

## Traps
- Never run two `swift build`s on one .build. A killed build can leave plugin output stale.
- After a protocol change, regenerate the engines with `scripts/generate-engine-machines.sh` (to a fixed point).
- The SwiftLint commit hook checks closure_end_indentation and 150-character lines.
