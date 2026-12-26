# Handoff: the second merge, PR 717 (26 Dec 2026, ~09:55 UTC)

Thread: "Run every model on one machine". Repo: github.com/RoyalPineapple/SwiftTLA. Swift 6.4.3.

## Where it stands
- PR 717 (`claude/project-thread-o53tkt-merge2` into main) is open and ready for review. Auto-merge is OFF and must stay
  off until the merge is decided by hand.
- **Head: `0ea57671d`** ("Count a send to a linked copy in the gate's send count"). Everything is pushed, and the
  working tree is clean.
- CI on 0ea57671d:
  - pull_request runs 51924247733 (tests) and 51924247749 (non-test checks; success).
  - TLC-backed dispatch 51924241999.
  - Expect the shape failures listed below in the `swift-test-suites (ordinary-testing)` job
    (CompositionShapeTests). Read every `recorded an issue` and `outcome` line, not only the first crash.
- **The merge rule** (the owner said "Land this" at 08:11 UTC; the coordinator set the conditions):
  - Both runs are green.
  - The reviewer ("Prove our checks are sound") has passed every change that alters what a check claims.
  - Merge by hand (squash), then tell the coordinator the merge commit.

## Reviews passed
- H8 (one count of sends per link, loud stop on a miss): PASS at `7ab5c057d`. H8 10, DTop 22, ZHost 21, ZTick 5, all
  equal to TLC.
- Stand-in counts for KnownGateGaps models: PASS at `0bd82fdbf`. No user model can reach them, and a missing count
  stops.
- Linked-copy send count: PASS at `0ea57671d`. CPoke, CPick and COuter each give 193 states, TLC 193. The probes are in
  project files soundness/review-merge2/recheck-0ea5/.

## What's left before 717 can merge
1. **List the 15 composer shapes as unreadable.** In Tests/CompositionShapeTests/ShapeCatalog.swift
   (`composedShapes`), give these `gap: .memberNotComposable`: WO_OC_NNS, WO_OC_NOS, WO_OC_NLN, WO_OC_NLS, WO_OC_PLA,
   WO_OC_PLN, WO_OC_PLS, WO_OC_PNA, WO_OC_PNS, WO_OC_POA, WO_OC_POS, T_OC_NLN, T_OC_PLN, WL_OC_NLN and WL_OC_PLN.
   - Each run gives outcome 111 (memberNotComposable), while the catalog says 100 (matches TLC).
   - Cause: `WiredSystemSyntax.holdsOnlyLinked` refuses owned copies (`!member.isCopies`). So a holder of links and
     owned copies has no composer view: P_WO_OC_NNS doesn't conform to `_LinkedComposable`, which a probe test
     confirmed. Its holder then marks it unreadable.
   - It was never measured as matching on this branch. Commit 68c7fa5f6 (WIP) copied the list wrongly.
   - The coordinator chose to list the shapes now and to fix them by merging the owned-copies branch after 717.
   - Then say in 717's description that these 15 can't be read yet.
2. **WL_OC_PNA and WL_OC_POA on `#check`** give 59 states and 95 edges; TLC gives 58 and 89.
   - The extra state: both copies rung, nothing in any queue, no replies, `sentIDs={M_PNA1,M_PNA2}`.
   - Main can't check these two at all (gap copiesThatHoldMembers there), so the only baseline is this branch.
   - The TLC graphs were re-recorded under the export's idle guard in 8f51af709, so they are fresh.
   - In progress: building CompositionShapeTests at fdc980e97, the commit before the send-count work, in worktree
     /home/user/wt-pre, to see whether it already gave 59 there.
   - If it gave 58 there, the send-count work caused this, and it gets fixed in 717.
   - If it gave 59 there too, name it in 717's description and fix it next. The coordinator's rule: it is #check's own
     answer, so it holds the merge until one of the two is settled.
3. **Recount the composer shapes** that really match TLC at the head. The owner was told 162 of 195. Check whether that
   count included the 15 above, and check that no other catalog entry was copied rather than measured.

## Build and test (Linux container)
- `export PATH=/opt/swift-dl/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH`.
- Full build: `swift build --build-tests -Xswiftc -warnings-as-errors`, about 70-80 minutes on 4 cores. One target:
  `swift build --target CompositionShapeTests --configuration debug -Xswiftc -assert-config -Xswiftc Debug`, about
  15 minutes cold. `--target` and `--build-tests` can't be combined.
- Runners are in `.build/out/Products/Debug-linux-x86_64/<Target>-test-runner --testing-library swift-testing [--filter X]`.
  Set `FINITE_GRAPH_TOOL_ROOT=<repo>/.build/finite-graph-tools` and `SWIFT_BACKTRACE=enable=no`. Keep the toolchain
  on PATH, or compile-probe tests fail with "swiftc: No such file".
- `--filter` matches test ids (suite or function names), not display names. It exits 69 when nothing matches.
- Shape suite: the CompositionShapeTests runner, about 40 s. Local results at 0ea57671d: those 17 failures and nothing
  else. RoomForHandlerSendsTests: 6 pass, plus 1 known issue. The SwiftTLATestingTests suite: 331 pass.
- Commit as `219578+RoyalPineapple@users.noreply.github.com`. Turn on the lint hook (`git config core.hooksPath .githooks`).
  Never force-push. Before you push, run `git fetch origin claude/project-thread-o53tkt-merge2 && git merge FETCH_HEAD`.
- Start a TLC-backed run with:
  `gh api -X POST repos/RoyalPineapple/SwiftTLA/actions/workflows/ci.yml/dispatches -f ref=claude/project-thread-o53tkt-merge2 -f 'inputs[tlc_backed_tests]=true'`.

## What's in 717 (beyond PRs 703, 705, 706)
- **B1:** a holder's own turns don't count as busy. **B2:** a refused send leaves the startup turns pending.
- **H8, one count of room per link:**
  - The gate counts what each step sends on each link (`Stmt.mostMessages` over the carried body, in ModelReader
    `Read.mostSends`). The count covers every link, named by its property, with zeros included.
  - The gate record carries it as `_mostSends_<module>`, and the macro reads it as `Model._swiftTLAMostSends`.
  - `#check` and the composer read it through `_gateMostSends`, which stops when a count is missing.
  - A delivery of a linked member's outputs is the step `$member.outputs`.
  - A model the macro judged alone carries its own table.
- **Linked copies:** a send to one copy writes into the copies' dictionary (`dictSetting`). The gate's link count now
  looks through it (`mostMessages(in:throughCopies: true)`, used by ModelReader only).
- **Stand-in counts:** test targets that can't run the gate plugin list their models in KnownGateGaps
  (`_knownGateGaps_<module>`). Only those models take `SwiftBackend.standInMostSends`. A stand-in cell that needs an
  owned member's link table stops (`_noStandInCount`).
- Also:
  - Awaited owned member path (MemberReader).
  - PON step names.
  - 15 composer traps become refusals.
  - Copies with supplied links start again.
  - ModelRun picks at random.
  - Own*.graph recorded from TLC.

## Known gaps, already named in 717's description
- **Room check for an owned member's own process turn (MEDIUM, also on main):**
  - `_mostSends` is nil for a member step, so `routing` skips the check.
  - QHost gives 5 states; TLC gives 4.
  - Safety claims are never wrongly held, but stuck-mailbox and liveness answers can differ.
- 13 AW shapes on `#check`'s old search (memberMismatch); the composer matches TLC on them.

## Follow-ups, in order, after 717
1. **QHost room check.**
   - The gate already writes a row for each owned member turn, named `member.action` (for example
     `checkout.reserveOfInventory`).
   - The generated `_mostSends` (SwiftBackend+System, around line 250) returns nil for `._inside_<role>(action)`. Map
     that case to `"<role>." + <the member action's name>`, and make SystemMachine.routing stop instead of `continue`
     when a holder with links has no row.
   - Recheck: QHost gives 4 (soundness/review-merge2/recheck-7b63/Q8.swift).
2. **OS_Desk / OS_Hall:** this is a process turn that calls an owned member with outputs. The composer silently finds 1
   state, while TLC and `#check` find the full graph. Make the composer refuse the shape by name, or fix it. It blocks
   switching `#check` to the composer, and OwnStepShapeTests lists it as a known issue.
3. **Count sends where the reader writes them**, instead of matching Expr shapes afterwards (reviewer's suggestion).
   - Today `appends` misses `optionalSome`/`replacingValue` wrappers (ProcessStorage.swift:72, 114), and nested
     copy-then-property-then-copy selectors (LinkedDelivery.swift:221-233).
   - Add 1 at `LinkedDelivery.enqueue`, MemberReader's `.send` route and `Held.write` instead. An `if` counts its
     larger arm.
   - Then delete `throughCopies`.
4. **Owned copies in the composer:** merge `claude/project-thread-o53tkt-owned-copies-wip` (handoff/owned-copies-and-generics.md).
   That makes `holdsOnlyLinked` accept owned copies, which clears the 15 shapes above. Still open there: T_OC_PLA and
   WO_OC_PLA lose states (110/196 against TLC 169/398).
5. **Move the KnownGateGaps linked holders** (41 in SwiftTLATests, plus some in TestingTests) into a plugin target such
   as CheckFixtures. Then delete `standInMostSends`, `_noStandInCount` and `_knownGateGaps_`.
6. The refusal for a `@Linked` holder with a `@Process` names the wrong cause.
7. Later: the idle guard as an antecedent of NoUnacceptedMessage (soundness/review-export-idle/REPORT.md). Also trace
   the "Corrupted JSON" build-log lines, which don't break the build.
