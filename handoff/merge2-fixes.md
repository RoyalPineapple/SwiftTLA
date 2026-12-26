# Handoff: the second merge (26 Dec 2026, ~00:40 UTC)

Thread: "Run every model on one machine". Repo: github.com/RoyalPineapple/SwiftTLA. Swift 6.4.3.

## Where it stands
- PR 717 (`claude/project-thread-o53tkt-merge2` into main) is open, ready for review, with auto-merge OFF.
  Head is `7ab5c057d`.
- CI on that head: the pull_request run, plus TLC-backed run 51867810651, started by hand.
- Merge it only once both are green AND "Prove our checks are sound" has rechecked H8 at the head. Then arm auto-merge
  (`gh api -X PUT repos/RoyalPineapple/SwiftTLA/pulls/717/ccr/auto_merge -f merge_method=squash`).
- CI note: a draft PR skips the real test jobs, and marking it ready does not start a new run. To start one, push.

## What's in it (beyond PRs 703, 705, 706)
- **B1:** a holder's own turns no longer count as busy (`SystemMachine.insideSteps`). The reviewer rechecked it and it passes.
- **B2:** a refused send leaves the startup turns pending (HeldModel trial apply).
- **H8 / room per link, one count:**
  - The gate counts what each step sends on each link with `Stmt.mostMessages` over the carried body
    (ModelReader, `Read.mostSends`). It covers every link, named by its property (`svc`), with zeros included.
  - The plugin writes the counts into the gate record as `_mostSends_<module>`. The macro reads them as
    `Model._swiftTLAMostSends`.
  - `#check`'s system machine and the composer read them through `_gateMostSends`, which stops the program if a
    count is missing.
  - Deliveries of a linked member's outputs use the gate step `$member.outputs`.
  - `LinkedSendCount` no longer reserves anything.
  - Tests: RoomForHandlerSendsTests. H8 gives 10 states on #check (TLC 10). D8_Top (delivery) gives 22 (TLC 22).
    The composer refuses H8 as notComposable (known gap: holder of links and owned members).
- **Awaited owned member:** an `if` that says nothing before the answer is accepted (MemberReader). Tests:
  GateTests/AwaitedMemberPathTests.
- **PON step names:** from `_swiftTLATurns`.
- **15 composer traps become refusals.**
- **Copies with supplied links:** start again. The check now reads the copy's own supplied links (SystemMembers `built`).
- **ModelRun (test support):** picks at random, as the app does.
- **Own-step graphs:** Own*.graph recorded from TLC (OwnTick 4/4, OwnTickW 8/10, OwnSpin 4/6, OwnSay 12/17).

## Still listed as gaps
- 18 T_OC/WL_OC shapes: no links-holder-with-owned-copies view.
- 13 AW shapes on `#check`'s old search (memberMismatch). The composer matches TLC.
- **BLOCKER for switching `#check` to the composer:** on OS_Desk and OS_Hall (a process turn that calls an owned member
  with outputs), the composer silently finds 1 state and 0 edges. TLC and `#check` find the whole graph. A check on the
  composer would then report "held" for a graph it never explored. Right after 717: make the composer refuse this shape
  by name, or fix it. Until then OwnStepShapeTests lists it as a known issue.
- The refusal for a `@Linked` holder with a `@Process` names the wrong cause ("`X` is not a `@TLAModel` the gate
  accepted").

## Later
- Add the idle guard as an antecedent of the NoUnacceptedMessage claim (soundness/review-export-idle/REPORT.md).
- The "Corrupted JSON … unexpected end of file" lines while building a gated target: not traced yet. The build still
  succeeds.

## Stand-in send counts for KnownGateGaps models (26 Dec, coordinator OK'd for 717)
- Models in SwiftTLATests, TestingTests, ParityTests and CompositionShapeTests have no gate record, because those targets can't run the plugin. Each is on its target's KnownGateGaps list (`_knownGateGaps_<module>`), and only those take `SwiftBackend.standInMostSends` (compiler's count of send sites). Every other model reads the gate's count, and a missing count stops (`_gateMostSends`). Test: RoomForHandlerSendsTests.aStepWithoutACountStops.
- FOLLOW-UP (deletes the stand-in): move the listed linked holders (41 in SwiftTLATests, plus TestingTests ones) into a plugin target like CheckFixtures, remove their KnownGateGaps lines, then delete standInMostSends and `_knownGateGaps_`.

## Room check skipped for an owned member's own process turn (reviewer, 26 Dec 06:19 UTC, MEDIUM)
- `_mostSends` is nil for a member's step, so `routing` skips the room check; #check lets the turn run with the holder's link full (QHost probe, soundness/review-merge2/recheck-7b63/Q8.swift: #check 5 states, TLC 4). Same on main (SystemMachine `most[carried]` miss → continue), so not a 717 regression.
- FIX (reviewer accepts): gate writes a row per owned member turn (holder's handler most over the outputs that turn can say); a step of a holder with links with no row stops instead of `continue`. Recheck: QHost gives 4. Next after 717, with the OS_Desk/OS_Hall refusal.
