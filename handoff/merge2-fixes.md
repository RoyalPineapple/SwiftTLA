# Handoff: the second merge, PR 717 (26 Dec 2026, ~11:40 UTC). CODEX OWNS THE BRANCH NOW.

Thread: "Run every model on one machine". Repo: github.com/RoyalPineapple/SwiftTLA. Swift 6.4.3.

## Where it stands
- PR 717 (`claude/project-thread-o53tkt-merge2` into main) is open and ready for review. Auto-merge is OFF and must stay
  off until the merge is decided by hand.
- **Head: `32d414326`.** Everything is pushed. Nothing exists only on the Claude container: the only local edit was
  Package.swift (to build only the shape and gate tests), and it was reverted, not committed.
- The push of 32d414326 started a new pull_request CI run. No TLC-backed run has been started on it yet (command below).
- **The merge rule** (the owner said "Land this" at 08:11 UTC; the coordinator set the conditions):
  - Both runs are green.
  - The reviewer ("Prove our checks are sound") has passed every change that alters what a check claims.
  - Merge by hand (squash), then tell the coordinator the merge commit.

## The last three commits
- `0ea57671d`: the gate counts a send to a linked copy (`mostMessages(in:throughCopies: true)`, ModelReader only).
  Reviewer PASS (CPoke, CPick and COuter each 193 states, TLC 193).
- `e15ab62b6`: 15 composer shapes listed as `memberNotComposable`: WO_OC_NNS, NOS, NLN, NLS, PLA, PLN, PLS, PNA, PNS,
  POA and POS, plus T_OC_NLN, T_OC_PLN, WL_OC_NLN and WL_OC_PLN.
  - Cause: `holdsOnlyLinked` refuses owned copies, so a holder of links and owned copies has no composer view (a probe
    test confirmed it).
  - They were never measured as matching. Commit 68c7fa5f6 (WIP) copied the list wrongly.
  - Recount: 162 of 195 shapes match TLC on the composer, the same number the owner was told.
  - Every other catalog entry is checked by the test's exact outcome code, so no other entry was copied unmeasured.
- `32d414326`: #check keeps refusing owned copies whose process awaits an answer on a link their holder gives them
  (`SystemMembers` `awaitsOwned`, reason "owned copies whose process awaits an answer …").
  - Main and fdc980e97 refuse ALL such copies (copiesNotBuilt). Measured at fdc980e97: 24 shapes refused this way.
  - 717 started stepping "bound client" copies. For the await shapes that gives an extra state: the holder takes a
    second `add` before copy 1's call is made. WL_OC_PNA gives 59 states, TLC 58.
  - So these stay refused for now. The six PNA/POA owned-copies shapes (T/WO/WL × PNA/POA) are listed as
    `copiesThatHoldMembers` in ShapeCatalog.swift, scripts/composition-shapes.py and shapes.json.

## What is verified, and how
- At 0ea57671d, full `swift build --build-tests -Xswiftc -warnings-as-errors`: clean.
- At 0ea57671d, the shape suite failed only on the 15 composer shapes and on WL_OC_PNA/POA. The SwiftTLATestingTests
  suite passed 331. RoomForHandlerSendsTests passed 6, plus 1 known issue.
- With 32d414326's runtime change but before its catalog lines: a narrow build (shape and gate tests only) passed. The
  shape suite then failed on exactly the six PNA/POA shapes, with copiesNotBuilt, and on nothing else.
- NOT verified:
  - the shape suite with 32d414326's catalog lines;
  - a full build of 32d414326 with -warnings-as-errors;
  - the reviewer's look at the refusal.

## CI failures at 0ea57671d that are NOT shape tests (found after the handoff; read these first)
These are in the SwiftTLATests suite, in run 51924247733 job `swift-test-suites (ordinary)` and TLC-backed run
51924241999. They likely come from H8's room reservation now applying to own steps and deliveries on `#check`:
- SystemFollowsSchedulingModelTests.swift:105, "A check takes exactly the inside steps the model enables": 9 states
  of the splitter fixture where the machine takes fewer inside steps than the `SystemScheduling` engine model enables
  (e.g. `taken [] vs enabled …`). The machine now waits for room the scheduling model doesn't know about. Either the
  model must reserve the same room, or the reservation is wrong here. Decide which before changing the test.
- CheckingMachinesTogetherTests.swift:75, "a waiting delivery does happen": `recallArrives` is now violated (was
  satisfied). Probably the same reservation starving a delivery. A soundness question: compare with TLC on the export.
- LiveMachineTests.swift:91, "A full door refuses the input": only the refusal text changed ("A wire this step can
  send on is full" instead of "sends on"). Update the expected text.
- LinkedRunTests.swift:42 and :84 (courtRunsEndWhereTheCheckHasNoStep, aRefusedSenderIsWokenWhenRoomFrees): time
  out at 120 s. Possibly a run that waits for room forever.
- SystemSchedulingModelTests.swift:463 ("wires"): TLC timed out. Possibly unrelated.
My local runs missed these: I ran that suite without the toolchain on PATH and wrongly put its failures down to that.

## Next steps, in order
1. Run the shape suite on 32d414326: build, then run the CompositionShapeTests runner (commands below). Expect only the
   3 known issues.
2. Ask "Prove our checks are sound" to look at 32d414326's refusal. It changes what #check accepts, but only back to
   main's behavior.
3. Start the TLC-backed run (command below). Read every failure in both runs' logs, not only the first crash.
4. When both runs are green and the reviewer has passed it, squash-merge 717 and tell the coordinator the commit.

## Build and test (Linux container)
- The catalog says "Written by scripts/composition-shapes.py", but it has drifted from the script: the AW `awaitsAMember` gaps and the composer gaps were edited by hand. Don't regenerate it without first porting those into the script.
- A narrow build: edit Package.swift line 259 to keep `["CompositionShapeTests", "SwiftTLAGateTests"]` and run with `SWIFTTLA_PARITY_TESTS_ONLY=1 swift build --build-tests ...` (about 25 minutes). Never commit that edit.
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
   That makes `holdsOnlyLinked` accept owned copies, which clears the 15 composer shapes. Also fix the holder's busy rule for an owned copy whose process awaits a supplied link, then drop `awaitsOwned` and the six PNA/POA gaps. Still open there: T_OC_PLA and
   WO_OC_PLA lose states (110/196 against TLC 169/398).
5. **Move the KnownGateGaps linked holders** (41 in SwiftTLATests, plus some in TestingTests) into a plugin target such
   as CheckFixtures. Then delete `standInMostSends`, `_noStandInCount` and `_knownGateGaps_`.
6. The refusal for a `@Linked` holder with a `@Process` names the wrong cause.
7. Later: the idle guard as an antecedent of NoUnacceptedMessage (soundness/review-export-idle/REPORT.md). Also trace
   the "Corrupted JSON" build-log lines, which don't break the build.
