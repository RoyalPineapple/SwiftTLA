# Handoff: Infinite Deli chapter 4 and the room-first checker fix (PR 704)

Status, 25 Dec 11:20 UTC: the ruling is made and the fix is pushed. One check is left (check 3 below).

## The ruling
Before a step runs, it waits until there is room for the most it can send over all its branches. A step is one input action, one delivered message's handler, or one process turn. The runtime already did this (`LinkedActor` reserves `_linkMost` before a step). The export on `claude/project-thread-hvng2x` has done it since 531d8222. The Swift system checker checked room per send, so it counted extra states that the app can never reach.

## The fix: bd765b72 on `claude/project-thread-hvng2x`
- `Sources/SwiftTLA/Checker/SystemMachine.swift`: `routing(_:onto:reserving:)` refuses a step when a wire it can send on lacks room for its most. `accepts()` ignores room (`SystemRoom.ignored`), so a receiver that only waits for room is not counted as refusing a message.
- `Sources/SwiftTLA/Checker/SystemMembers.swift`: the new `Spec._mostSends(_:)` requirement, which defaults to `[:]`.
- `Sources/Compiler/Backends/Swift/SwiftBackend+System.swift`: it generates `_mostSends` from `LinkedSendCount`, for the holder's own actions and its output handlers.
- Chapter 4 is requoted: 17,162 states, 43,014 transitions, depth 43. That matches TLC. The `leftHungry` witness is nineteen steps.
- Not reserved yet: process turns of holders, sends made through calls to owned members, copies links, and port 0 (outputs to the holder). These are known gaps, not regressions.

## Check 1: Desk/Bell graph. DONE, and 704 may merge on it.
Model: `Desk` holds `@Linked(capacity: 1) var bell = Bell()`, and `press(@In(0...1) loud: Int)` does `#when(log.count < 2); log.append(loud); if loud == 1 { try $bell.send(.ring) }`. `Bell.ring()` counts.
- Run it: put the model in `Documentation/TheInfiniteDeli/Sources/04/`, add a test that prints `try await #check(Desk.self)`, then run `swift build --build-tests -j 4 && swift test --skip-build --filter <test>`.
- Expected: held, 10 states, 9 transitions. TLC on the export also gives 10 states and 9 edges. Before the fix, Swift gave 11.

## Check 2: the reviewer's case (`press` weakly fair, the bell not fair). DONE: no wrong "held" appears. 704 may merge on it.
The language can't make a bell's mailbox unfair, because every delivery is weakly fair. Two stand-ins were tried on main 98798ab4 (before) and on bd765b72 (after):
- A bell whose `ring` is `#when(!shut)` and is never opened. Both runs report `NoUnacceptedMessage violated` after one loud press, with 2 states.
- A bell whose own process toggles a Bool forever. Both runs report "never goes idle". There are 22 states before the fix and 20 after. The 2 extra states are a quiet press made while the ring waits.
Neither run says "held". One open question for the reviewer: the Claims line prints `pressedTwice held` next to a failed run. It's unclear whether that is a real verdict.

## Check 3: rerun the shapes that link members. OPEN. 704 waits for it.
- Command (repo root): `swift test --filter CompositionShapeTests`. It needs a full package build, so CI on the 704 head is the normal place to run it.
- Expected: it passes. Each shape without a gap must give the same graph as its TLC golden in `Tests/Fixtures/CompositionShapes/`. Those goldens didn't change, and they passed before the fix. So if the test passes, no shape's count changed. No shape among the 195 has branches that send different counts.
- If a shape fails: the test message gives Swift and TLC counts. Send them to "Merge the open pull requests" before merging.

## Not done
- `T_L1_Uneven` (the Desk/Bell model as a composition shape) isn't added. It needs an entry in `scripts/composition-shapes.py`, which writes `ShapeCatalog.swift` and `shapes.json`, and a TLC golden `.graph`.

## Follow-ups after the bd765b72 recheck (25 Dec 13:00 UTC)
- PR 713 (branch `claude/project-thread-oqmc3n`, base `claude/project-thread-hvng2x`, retarget to main after 704 lands): `_mostSends` counts `self.$m.send` and finds the `@Action` method whatever its spelling. Head 5e1b5e1b. Tests: `swift test --filter UnevenSendTests` (5 tests; expected Desk 10 states 9 edges, the others 9 states). Review: thread "Break-test three waiting changes" (first pass BLOCK on two spellings, fixed in 5e1b5e1b, recheck asked).
- Stuck mailboxes (wrong held on C_Circ, G_Once, G_PingT): ruled design and build plan in `handoff/stuck-mailbox.md`. Not started. Own branch stacked on 713, own review.
